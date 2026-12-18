import Foundation
import AppKit
import TabbyCore

public enum TerminalInputEncoder {
    public static func encodeKeyEvent(
        _ event: NSEvent,
        applicationCursorKeys: Bool,
        altIsMeta: OptionAsMetaMode
    ) -> Data? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Do not intercept Command shortcuts (handled by macOS menu/hotkeys)
        if flags.contains(.command) {
            return nil
        }

        let hasControl = flags.contains(.control)
        let hasShift = flags.contains(.shift)
        let hasOption = flags.contains(.option)
        let treatOptionAsMeta: Bool = {
            guard hasOption else { return false }
            switch altIsMeta {
            case .none: return false
            case .both, .left, .right: return true
            }
        }()

        // Compute xterm modifier parameter: 1 + (shift?1:0) + (alt?2:0) + (ctrl?4:0)
        let modCode = 1 + (hasShift ? 1 : 0) + (treatOptionAsMeta ? 2 : 0) + (hasControl ? 4 : 0)

        // Special keys by keyCode
        switch event.keyCode {
        case 36, 76: // Return / Keypad Enter
            return Data(treatOptionAsMeta ? [0x1B, 0x0D] : [0x0D])
        case 51: // Backspace / Delete
            if hasControl { return Data([0x08]) }
            return Data(treatOptionAsMeta ? [0x1B, 0x7F] : [0x7F])
        case 117: // Forward Delete
            return csiTilde(3, modCode: modCode)
        case 48: // Tab
            if hasShift { return Data("\u{1B}[Z".utf8) }
            return Data([0x09])
        case 53: // Escape
            return Data([0x1B])
        case 126: // Up Arrow
            return arrowSequence("A", appCursor: applicationCursorKeys, modCode: modCode)
        case 125: // Down Arrow
            return arrowSequence("B", appCursor: applicationCursorKeys, modCode: modCode)
        case 124: // Right Arrow
            return arrowSequence("C", appCursor: applicationCursorKeys, modCode: modCode)
        case 123: // Left Arrow
            return arrowSequence("D", appCursor: applicationCursorKeys, modCode: modCode)
        case 115: // Home
            return arrowSequence("H", appCursor: applicationCursorKeys, modCode: modCode)
        case 119: // End
            return arrowSequence("F", appCursor: applicationCursorKeys, modCode: modCode)
        case 116: // Page Up
            return csiTilde(5, modCode: modCode)
        case 121: // Page Down
            return csiTilde(6, modCode: modCode)
        case 122: return fKeySS3("P", modCode: modCode) // F1
        case 120: return fKeySS3("Q", modCode: modCode) // F2
        case 99:  return fKeySS3("R", modCode: modCode) // F3
        case 118: return fKeySS3("S", modCode: modCode) // F4
        case 96:  return csiTilde(15, modCode: modCode) // F5
        case 97:  return csiTilde(17, modCode: modCode) // F6
        case 98:  return csiTilde(18, modCode: modCode) // F7
        case 100: return csiTilde(19, modCode: modCode) // F8
        case 101: return csiTilde(20, modCode: modCode) // F9
        case 109: return csiTilde(21, modCode: modCode) // F10
        case 103: return csiTilde(23, modCode: modCode) // F11
        case 111: return csiTilde(24, modCode: modCode) // F12
        default:
            break
        }

        // Control + character (Ctrl+A..Z, Ctrl+[, Ctrl+\, Ctrl+], Ctrl+Space, Ctrl+_)
        if hasControl, let chars = event.charactersIgnoringModifiers, let first = chars.utf8.first {
            let upper = (first >= 97 && first <= 122) ? (first - 32) : first
            if upper >= 64 && upper <= 95 { // @, A..Z, [, \, ], ^, _
                let ctrlByte = upper - 64
                return Data(treatOptionAsMeta ? [0x1B, ctrlByte] : [ctrlByte])
            }
            if first == 32 { // Ctrl+Space -> NUL
                return Data([0x00])
            }
            if first == 47 { // Ctrl+/ -> 0x1F
                return Data([0x1F])
            }
        }

        // Option-as-Meta with printable character
        if treatOptionAsMeta, let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            var bytes = Data([0x1B])
            bytes.append(Data(chars.utf8))
            return bytes
        }

        // Regular UTF-8 characters
        if let chars = event.characters, !chars.isEmpty {
            return Data(chars.utf8)
        }
        return nil
    }

    public static func encodePaste(_ text: String, bracketed: Bool) -> Data {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\r")
            .replacingOccurrences(of: "\n", with: "\r")
        if bracketed {
            return Data("\u{1B}[200~\(normalized)\u{1B}[201~".utf8)
        }
        return Data(normalized.utf8)
    }

    public static func encodeSGRMouse(button: Int, col: Int, row: Int, isRelease: Bool) -> Data {
        let suffix = isRelease ? "m" : "M"
        return Data("\u{1B}[<\(button);\(col + 1);\(row + 1)\(suffix)".utf8)
    }

    private static func arrowSequence(_ letter: String, appCursor: Bool, modCode: Int) -> Data {
        if modCode > 1 {
            return Data("\u{1B}[1;\(modCode)\(letter)".utf8)
        }
        let prefix = appCursor ? "\u{1B}O" : "\u{1B}["
        return Data("\(prefix)\(letter)".utf8)
    }

    private static func csiTilde(_ num: Int, modCode: Int) -> Data {
        if modCode > 1 {
            return Data("\u{1B}[\(num);\(modCode)~".utf8)
        }
        return Data("\u{1B}[\(num)~".utf8)
    }

    private static func fKeySS3(_ letter: String, modCode: Int) -> Data {
        if modCode > 1 {
            return Data("\u{1B}[1;\(modCode)\(letter)".utf8)
        }
        return Data("\u{1B}O\(letter)".utf8)
    }
}
