import Foundation
import TabbyCore

public final class VTParser: @unchecked Sendable {
    private enum State {
        case ground
        case escape
        case escapeIntermediate
        case csiEntry
        case csiParam
        case oscString
        case oscEscape
        case dcsIgnore
        case dcsEscape
    }

    public let buffer: TerminalBuffer

    public var onWriteBack: ((Data) -> Void)?
    public var onTitleChange: ((String) -> Void)?
    public var onCWDChange: ((String) -> Void)?
    public var onBell: (() -> Void)?
    public var onClipboardCopy: ((String) -> Void)?
    public var onSudoPromptDetected: (() -> Void)?

    private var state: State = .ground
    private var utf8Bytes: [UInt8] = []
    private var utf8ExpectedLength: Int = 0

    private var csiPrefix: UInt8 = 0
    private var csiParams: String = ""
    private var oscBuffer: [UInt8] = []
    private var escIntermediate: UInt8 = 0

    // Rolling tail for sudo prompt detection
    private var recentLineTail: String = ""

    public init(buffer: TerminalBuffer) {
        self.buffer = buffer
    }

    public func feed(_ data: Data) {
        buffer.withLock {
            for byte in data {
                processByte(byte)
            }
        }
    }

    private func processByte(_ byte: UInt8) {
        // Handle multi-byte UTF-8 continuation in ground state
        if state == .ground && utf8ExpectedLength > 0 {
            if (byte & 0xC0) == 0x80 {
                utf8Bytes.append(byte)
                if utf8Bytes.count == utf8ExpectedLength {
                    if let str = String(bytes: utf8Bytes, encoding: .utf8),
                       let scalar = str.unicodeScalars.first {
                        let w = UnicodeWidth.width(of: scalar)
                        if w > 0 {
                            buffer.putCharacter(Character(scalar), width: w)
                        }
                    }
                    utf8Bytes.removeAll(keepingCapacity: true)
                    utf8ExpectedLength = 0
                }
                return
            } else {
                // Invalid continuation; reset and process current byte normally
                utf8Bytes.removeAll(keepingCapacity: true)
                utf8ExpectedLength = 0
            }
        }

        // C0 controls that execute anywhere except inside OSC/DCS
        if state != .oscString && state != .oscEscape && state != .dcsIgnore && state != .dcsEscape {
            switch byte {
            case 0x1B: // ESC
                state = .escape
                escIntermediate = 0
                return
            case 0x18, 0x1A: // CAN, SUB
                state = .ground
                return
            default:
                break
            }
        }

        switch state {
        case .ground:
            handleGround(byte)
        case .escape:
            handleEscape(byte)
        case .escapeIntermediate:
            if byte >= 0x30 && byte <= 0x7E {
                // Charset designation (e.g. ESC ( B) - ignored cleanly
                state = .ground
            } else if byte < 0x20 || byte > 0x2F {
                state = .ground
            }
        case .csiEntry:
            handleCSIEntry(byte)
        case .csiParam:
            handleCSIParam(byte)
        case .oscString:
            if byte == 0x07 { // BEL terminates OSC
                dispatchOSC()
                state = .ground
            } else if byte == 0x1B {
                state = .oscEscape
            } else if oscBuffer.count < 65_536 {
                oscBuffer.append(byte)
            }
        case .oscEscape:
            if byte == 0x5C { // ST (ESC \)
                dispatchOSC()
                state = .ground
            } else {
                state = .ground
                handleEscape(byte)
            }
        case .dcsIgnore:
            if byte == 0x1B {
                state = .dcsEscape
            }
        case .dcsEscape:
            if byte == 0x5C {
                state = .ground
            } else {
                state = .dcsIgnore
            }
        }
    }

    private func handleGround(_ byte: UInt8) {
        switch byte {
        case 0x00:
            break
        case 0x07: // BEL
            onBell?()
        case 0x08: // BS
            buffer.pendingWrap = false
            if buffer.cursorCol > 0 {
                buffer.cursorCol -= 1
                buffer.markDirty()
            }
        case 0x09: // HT (Tab)
            buffer.tabForward()
            buffer.markDirty()
        case 0x0A, 0x0B, 0x0C: // LF, VT, FF
            recentLineTail.removeAll(keepingCapacity: true)
            buffer.lineFeed()
        case 0x0D: // CR
            buffer.pendingWrap = false
            buffer.cursorCol = 0
            buffer.markDirty()
        case 0x0E, 0x0F: // SO, SI
            break
        case 0x20...0x7E: // Printable ASCII
            let scalar = UnicodeScalar(byte)
            buffer.putCharacter(Character(scalar), width: 1)
            trackSudoPrompt(Character(scalar))
        case 0xC2...0xDF:
            utf8Bytes = [byte]
            utf8ExpectedLength = 2
        case 0xE0...0xEF:
            utf8Bytes = [byte]
            utf8ExpectedLength = 3
        case 0xF0...0xF4:
            utf8Bytes = [byte]
            utf8ExpectedLength = 4
        default:
            break
        }
    }

    private func trackSudoPrompt(_ ch: Character) {
        recentLineTail.append(ch)
        if recentLineTail.count > 64 {
            recentLineTail.removeFirst(recentLineTail.count - 64)
        }
        if ch == ":" || ch == " " {
            let lower = recentLineTail.lowercased()
            if lower.contains("[sudo] password for") || lower.hasSuffix("password:") {
                recentLineTail.removeAll(keepingCapacity: true)
                onSudoPromptDetected?()
            }
        }
    }

    private func handleEscape(_ byte: UInt8) {
        switch byte {
        case 0x5B: // '[' -> CSI
            state = .csiEntry
            csiPrefix = 0
            csiParams.removeAll(keepingCapacity: true)
        case 0x5D: // ']' -> OSC
            state = .oscString
            oscBuffer.removeAll(keepingCapacity: true)
        case 0x50, 0x58, 0x5E, 0x5F: // DCS, SOS, PM, APC
            state = .dcsIgnore
        case 0x20...0x2F: // Intermediate bytes e.g. '(', ')'
            escIntermediate = byte
            state = .escapeIntermediate
        case 0x37: // ESC 7 (DECSC)
            buffer.saveCursor()
            state = .ground
        case 0x38: // ESC 8 (DECRC)
            buffer.restoreCursor()
            state = .ground
        case 0x44: // ESC D (IND)
            buffer.lineFeed()
            state = .ground
        case 0x45: // ESC E (NEL)
            buffer.cursorCol = 0
            buffer.lineFeed()
            state = .ground
        case 0x48: // ESC H (HTS)
            buffer.tabStops.insert(buffer.cursorCol)
            state = .ground
        case 0x4D: // ESC M (RI)
            buffer.reverseIndex()
            state = .ground
        case 0x63: // ESC c (RIS Full Reset)
            buffer.reset()
            state = .ground
        case 0x3D: // ESC = (DECKPAM)
            buffer.applicationKeypad = true
            state = .ground
        case 0x3E: // ESC > (DECKPNM)
            buffer.applicationKeypad = false
            state = .ground
        default:
            state = .ground
        }
    }

    private func handleCSIEntry(_ byte: UInt8) {
        if byte == 0x3F || byte == 0x3E || byte == 0x3C || byte == 0x3D { // ?, >, <, =
            csiPrefix = byte
            state = .csiParam
        } else {
            state = .csiParam
            handleCSIParam(byte)
        }
    }

    private func handleCSIParam(_ byte: UInt8) {
        if (byte >= 0x30 && byte <= 0x3B) || (byte >= 0x20 && byte <= 0x2F) {
            csiParams.append(Character(UnicodeScalar(byte)))
        } else if byte >= 0x40 && byte <= 0x7E {
            dispatchCSI(finalByte: byte)
            state = .ground
        } else {
            state = .ground
        }
    }

    private func parseParams(defaultValue: Int = 0) -> [Int] {
        // Strip trailing space intermediate bytes (e.g. DECSCUSR "2 q")
        let cleaned = csiParams.trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty { return [] }
        return cleaned.split(separator: ";", omittingEmptySubsequences: false).map { part in
            if part.isEmpty { return defaultValue }
            // Support colon sub-parameters by taking first integer when needed
            let first = part.split(separator: ":").first ?? part
            return Int(first) ?? defaultValue
        }
    }

    private func dispatchCSI(finalByte: UInt8) {
        let params = parseParams()
        let p0 = params.first ?? 0
        let p0Default1 = max(1, p0 == 0 ? 1 : p0)

        if csiPrefix == 0x3F { // DEC Private Mode (?...)
            switch finalByte {
            case 0x68: // 'h' DECSET
                for p in params { setDECPrivateMode(p, enabled: true) }
            case 0x6C: // 'l' DECRST
                for p in params { setDECPrivateMode(p, enabled: false) }
            default:
                break
            }
            return
        }

        if csiPrefix == 0x3E { // Secondary DA (>c)
            if finalByte == 0x63 {
                // Report xterm compatible version
                onWriteBack?(Data("\u{1B}[>0;276;0c".utf8))
            }
            return
        }

        switch finalByte {
        case 0x41: // 'A' CUU Cursor Up
            buffer.pendingWrap = false
            let minRow = buffer.originMode ? buffer.scrollTop : 0
            buffer.cursorRow = max(minRow, buffer.cursorRow - p0Default1)
            buffer.markDirty()

        case 0x42, 0x65: // 'B' CUD / 'e' VPR Cursor Down
            buffer.pendingWrap = false
            let maxRow = buffer.originMode ? buffer.scrollBottom : (buffer.rows - 1)
            buffer.cursorRow = min(maxRow, buffer.cursorRow + p0Default1)
            buffer.markDirty()

        case 0x43, 0x61: // 'C' CUF / 'a' HPR Cursor Forward
            buffer.pendingWrap = false
            buffer.cursorCol = min(buffer.cols - 1, buffer.cursorCol + p0Default1)
            buffer.markDirty()

        case 0x44: // 'D' CUB Cursor Back
            buffer.pendingWrap = false
            buffer.cursorCol = max(0, buffer.cursorCol - p0Default1)
            buffer.markDirty()

        case 0x45: // 'E' CNL Cursor Next Line
            buffer.pendingWrap = false
            buffer.cursorRow = min(buffer.rows - 1, buffer.cursorRow + p0Default1)
            buffer.cursorCol = 0
            buffer.markDirty()

        case 0x46: // 'F' CPL Cursor Preceding Line
            buffer.pendingWrap = false
            buffer.cursorRow = max(0, buffer.cursorRow - p0Default1)
            buffer.cursorCol = 0
            buffer.markDirty()

        case 0x47, 0x60: // 'G' CHA / '`' HPA Cursor Horizontal Absolute
            buffer.pendingWrap = false
            buffer.cursorCol = max(0, min(buffer.cols - 1, p0Default1 - 1))
            buffer.markDirty()

        case 0x48, 0x66: // 'H' CUP / 'f' HVP Cursor Position
            let row = max(1, (params.count >= 1 && params[0] > 0) ? params[0] : 1) - 1
            let col = max(1, (params.count >= 2 && params[1] > 0) ? params[1] : 1) - 1
            buffer.setCursor(row: row, col: col)

        case 0x4A: // 'J' ED Erase in Display
            buffer.eraseInDisplay(mode: p0)

        case 0x4B: // 'K' EL Erase in Line
            buffer.eraseInLine(mode: p0)

        case 0x4C: // 'L' IL Insert Lines
            buffer.insertLines(p0Default1)

        case 0x4D: // 'M' DL Delete Lines
            buffer.deleteLines(p0Default1)

        case 0x50: // 'P' DCH Delete Characters
            buffer.deleteChars(p0Default1)

        case 0x40: // '@' ICH Insert Blank Characters
            buffer.insertBlankChars(p0Default1)

        case 0x53: // 'S' SU Scroll Up
            buffer.scrollUp(count: p0Default1)

        case 0x54: // 'T' SD Scroll Down
            buffer.scrollDown(count: p0Default1)

        case 0x58: // 'X' ECH Erase Characters
            buffer.eraseChars(p0Default1)

        case 0x64: // 'd' VPA Vertical Position Absolute
            buffer.setCursor(row: p0Default1 - 1, col: buffer.cursorCol)

        case 0x67: // 'g' TBC Tab Clear
            if p0 == 0 {
                buffer.tabStops.remove(buffer.cursorCol)
            } else if p0 == 3 {
                buffer.tabStops.removeAll()
            }

        case 0x68: // 'h' SM Set Mode
            if params.contains(4) { buffer.insertMode = true }

        case 0x6C: // 'l' RM Reset Mode
            if params.contains(4) { buffer.insertMode = false }

        case 0x6D: // 'm' SGR Select Graphic Rendition
            applySGR(params.isEmpty ? [0] : params)

        case 0x6E: // 'n' DSR Device Status Report
            if p0 == 5 {
                onWriteBack?(Data("\u{1B}[0n".utf8))
            } else if p0 == 6 {
                let r = buffer.cursorRow + 1
                let c = buffer.cursorCol + 1
                onWriteBack?(Data("\u{1B}[\(r);\(c)R".utf8))
            }

        case 0x63: // 'c' DA1 Primary Device Attributes
            onWriteBack?(Data("\u{1B}[?62;22c".utf8))

        case 0x72: // 'r' DECSTBM Set Scrolling Region
            let top = max(1, (params.count >= 1 && params[0] > 0) ? params[0] : 1) - 1
            let bottom = ((params.count >= 2 && params[1] > 0) ? params[1] : buffer.rows) - 1
            buffer.setScrollRegion(top: top, bottom: bottom)

        case 0x73: // 's' SCOSC Save Cursor
            buffer.saveCursor()

        case 0x75: // 'u' SCORC Restore Cursor
            buffer.restoreCursor()

        case 0x71: // 'q' DECSCUSR Cursor Style (when preceded by space)
            if csiParams.hasSuffix(" ") {
                switch p0 {
                case 0, 1, 2: buffer.cursorShapeOverride = .block
                case 3, 4:    buffer.cursorShapeOverride = .underline
                case 5, 6:    buffer.cursorShapeOverride = .beam
                default: break
                }
                buffer.markDirty()
            }

        default:
            break
        }
    }

    private func setDECPrivateMode(_ mode: Int, enabled: Bool) {
        switch mode {
        case 1: // DECCKM Application Cursor Keys
            buffer.applicationCursorKeys = enabled
        case 6: // DECOM Origin Mode
            buffer.originMode = enabled
            buffer.setCursor(row: 0, col: 0)
        case 7: // DECAWM Auto-wrap
            buffer.autoWrapMode = enabled
        case 25: // DECTCEM Cursor Visible
            buffer.cursorVisible = enabled
            buffer.markDirty()
        case 47, 1047:
            if enabled { buffer.enterAlternateScreen(saveCursor: false) }
            else { buffer.exitAlternateScreen(restoreCursor: false) }
        case 1049:
            if enabled { buffer.enterAlternateScreen(saveCursor: true) }
            else { buffer.exitAlternateScreen(restoreCursor: true) }
        case 1000:
            buffer.mouseTrackingMode = enabled ? .normal : .none
        case 1002:
            buffer.mouseTrackingMode = enabled ? .buttonEvent : .none
        case 1003:
            buffer.mouseTrackingMode = enabled ? .anyEvent : .none
        case 1004:
            buffer.focusReporting = enabled
        case 1006:
            buffer.sgrMouseMode = enabled
        case 2004:
            buffer.bracketedPasteMode = enabled
        default:
            break
        }
    }

    private func applySGR(_ params: [Int]) {
        var i = 0
        while i < params.count {
            let p = params[i]
            switch p {
            case 0:
                buffer.currentFG = .defaultColor
                buffer.currentBG = .defaultColor
                buffer.currentAttributes = []
            case 1: buffer.currentAttributes.insert(.bold)
            case 2: buffer.currentAttributes.insert(.dim)
            case 3: buffer.currentAttributes.insert(.italic)
            case 4: buffer.currentAttributes.insert(.underline)
            case 5, 6: buffer.currentAttributes.insert(.blink)
            case 7: buffer.currentAttributes.insert(.inverse)
            case 8: buffer.currentAttributes.insert(.hidden)
            case 9: buffer.currentAttributes.insert(.strikethrough)
            case 21, 22:
                buffer.currentAttributes.remove(.bold)
                buffer.currentAttributes.remove(.dim)
            case 23: buffer.currentAttributes.remove(.italic)
            case 24: buffer.currentAttributes.remove(.underline)
            case 25: buffer.currentAttributes.remove(.blink)
            case 27: buffer.currentAttributes.remove(.inverse)
            case 28: buffer.currentAttributes.remove(.hidden)
            case 29: buffer.currentAttributes.remove(.strikethrough)
            case 30...37:
                buffer.currentFG = .ansi(UInt8(p - 30))
            case 38:
                if i + 2 < params.count && params[i + 1] == 5 {
                    buffer.currentFG = .indexed(UInt8(max(0, min(255, params[i + 2]))))
                    i += 2
                } else if i + 4 < params.count && params[i + 1] == 2 {
                    let r = UInt8(max(0, min(255, params[i + 2])))
                    let g = UInt8(max(0, min(255, params[i + 3])))
                    let b = UInt8(max(0, min(255, params[i + 4])))
                    buffer.currentFG = .rgb(r, g, b)
                    i += 4
                }
            case 39:
                buffer.currentFG = .defaultColor
            case 40...47:
                buffer.currentBG = .ansi(UInt8(p - 40))
            case 48:
                if i + 2 < params.count && params[i + 1] == 5 {
                    buffer.currentBG = .indexed(UInt8(max(0, min(255, params[i + 2]))))
                    i += 2
                } else if i + 4 < params.count && params[i + 1] == 2 {
                    let r = UInt8(max(0, min(255, params[i + 2])))
                    let g = UInt8(max(0, min(255, params[i + 3])))
                    let b = UInt8(max(0, min(255, params[i + 4])))
                    buffer.currentBG = .rgb(r, g, b)
                    i += 4
                }
            case 49:
                buffer.currentBG = .defaultColor
            case 90...97:
                buffer.currentFG = .ansi(UInt8(p - 90 + 8))
            case 100...107:
                buffer.currentBG = .ansi(UInt8(p - 100 + 8))
            default:
                break
            }
            i += 1
        }
    }

    private func dispatchOSC() {
        guard let str = String(bytes: oscBuffer, encoding: .utf8),
              let semi = str.firstIndex(of: ";") else {
            return
        }
        let codeStr = String(str[..<semi])
        let payload = String(str[str.index(after: semi)...])

        switch codeStr {
        case "0", "1", "2":
            buffer.title = payload
            onTitleChange?(payload)

        case "7": // Current working directory: file://hostname/path
            if let url = URL(string: payload), url.isFileURL {
                buffer.currentWorkingDirectory = url.path
                onCWDChange?(url.path)
            } else if payload.hasPrefix("file://") {
                let withoutScheme = payload.dropFirst("file://".count)
                if let slash = withoutScheme.firstIndex(of: "/") {
                    let rawPath = String(withoutScheme[slash...])
                    let decoded = rawPath.removingPercentEncoding ?? rawPath
                    buffer.currentWorkingDirectory = decoded
                    onCWDChange?(decoded)
                }
            }

        case "8": // Hyperlinks: OSC 8 ; params ; uri ST
            if let secondSemi = payload.firstIndex(of: ";") {
                let uri = String(payload[payload.index(after: secondSemi)...])
                buffer.currentHyperlink = uri.isEmpty ? nil : uri
            }

        case "52": // Clipboard: OSC 52 ; c ; base64
            if let secondSemi = payload.firstIndex(of: ";") {
                let b64 = String(payload[payload.index(after: secondSemi)...])
                if let decoded = Data(base64Encoded: b64),
                   let text = String(data: decoded, encoding: .utf8) {
                    onClipboardCopy?(text)
                }
            }

        default:
            break
        }
    }
}
