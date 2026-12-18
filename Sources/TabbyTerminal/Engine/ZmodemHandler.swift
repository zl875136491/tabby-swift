import Foundation
import AppKit

public enum ZmodemDirection: String, Equatable, Sendable {
    case download // remote `sz` -> local Mac
    case upload   // local Mac -> remote `rz`
}

public struct ZmodemTransferState: Equatable, Sendable {
    public var isActive: Bool
    public var direction: ZmodemDirection
    public var filename: String
    public var bytesTransferred: Int64
    public var totalBytes: Int64
    public var statusMessage: String

    public static let idle = ZmodemTransferState(
        isActive: false,
        direction: .download,
        filename: "",
        bytesTransferred: 0,
        totalBytes: 0,
        statusMessage: ""
    )

    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, Double(bytesTransferred) / Double(totalBytes))
    }

    public var formattedProgress: String {
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        let done = fmt.string(fromByteCount: bytesTransferred)
        if totalBytes > 0 {
            let total = fmt.string(fromByteCount: totalBytes)
            return "\(done) / \(total)"
        }
        return done
    }
}

/// Pure-Swift Zmodem (rz / sz) protocol engine for native macOS terminal sessions.
public final class ZmodemHandler: @unchecked Sendable {
    // Zmodem control bytes
    public static let ZPAD: UInt8 = 0x2A   // '*'
    public static let ZDLE: UInt8 = 0x18   // CAN
    public static let ZBIN: UInt8 = 0x41   // 'A' (16-bit CRC binary header)
    public static let ZHEX: UInt8 = 0x42   // 'B' (16-bit CRC hex header)
    public static let ZBIN32: UInt8 = 0x43 // 'C' (32-bit CRC binary header)

    // Frame types
    public static let ZRQINIT: UInt8 = 0
    public static let ZRINIT: UInt8 = 1
    public static let ZSINIT: UInt8 = 2
    public static let ZACK: UInt8 = 3
    public static let ZFILE: UInt8 = 4
    public static let ZSKIP: UInt8 = 5
    public static let ZNAK: UInt8 = 6
    public static let ZABORT: UInt8 = 7
    public static let ZFIN: UInt8 = 8
    public static let ZRPOS: UInt8 = 9
    public static let ZDATA: UInt8 = 10
    public static let ZEOF: UInt8 = 11
    public static let ZCAN: UInt8 = 16

    // Subpacket frame-end bytes after ZDLE
    public static let ZCRCE: UInt8 = 0x68 // 'h'
    public static let ZCRCG: UInt8 = 0x69 // 'i'
    public static let ZCRCQ: UInt8 = 0x6A // 'j'
    public static let ZCRCW: UInt8 = 0x6B // 'k'

    public static let cancelSequence = Data([0x18, 0x18, 0x18, 0x18, 0x18, 0x08, 0x08, 0x08, 0x08, 0x08])
    private static let zrqinitSignature = Data([0x2A, 0x2A, 0x18, 0x42, 0x30, 0x30]) // **\x18B00 (sz)
    private static let zrinitSignature  = Data([0x2A, 0x2A, 0x18, 0x42, 0x30, 0x31]) // **\x18B01 (rz)

    private enum Mode {
        case idle
        case downloadingWaitHeader
        case downloadingZFileData
        case downloadingZData
        case uploadingSelectFiles
        case uploadingWaitZRPOS
        case uploadingWaitNextZRINIT
    }

    public var onSendToRemote: ((Data) -> Void)?
    public var onPassThroughToTerminal: ((Data) -> Void)?
    public var onStateChange: ((ZmodemTransferState) -> Void)?

    private let lock = NSLock()
    private var mode: Mode = .idle
    private var rxBuffer = Data()
    private var state: ZmodemTransferState = .idle

    // Download state
    private var downloadDirURL: URL?
    private var currentFileHandle: FileHandle?
    private var currentFileURL: URL?
    private var currentFileName: String = ""
    private var currentFileSize: Int64 = 0
    private var currentBytesReceived: Int64 = 0

    // Upload state
    private var uploadQueue: [URL] = []
    private var currentUploadURL: URL?
    private var currentUploadData: Data?
    private var uploadCancelled: Bool = false

    public init() {}

    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mode != .idle
    }

    /// Process incoming bytes from PTY/SSH. Returns bytes that should pass through to VTParser.
    public func processIncoming(_ data: Data) {
        lock.lock()
        if mode == .idle {
            // Fast path: scan for **\x18B00 or **\x18B01
            if let range = data.range(of: Self.zrqinitSignature) {
                let prefix = data.prefix(upTo: range.lowerBound)
                let rest = data.suffix(from: range.lowerBound)
                mode = .downloadingWaitHeader
                rxBuffer = Data(rest)
                lock.unlock()
                if !prefix.isEmpty { onPassThroughToTerminal?(Data(prefix)) }
                beginDownloadSession()
                return
            }
            if let range = data.range(of: Self.zrinitSignature) {
                let prefix = data.prefix(upTo: range.lowerBound)
                mode = .uploadingSelectFiles
                rxBuffer.removeAll()
                lock.unlock()
                if !prefix.isEmpty { onPassThroughToTerminal?(Data(prefix)) }
                beginUploadSession()
                return
            }
            lock.unlock()
            onPassThroughToTerminal?(data)
            return
        }

        // Active Zmodem session
        rxBuffer.append(data)
        lock.unlock()
        pumpActiveSession()
    }

    public func cancel() {
        lock.lock()
        uploadCancelled = true
        cleanupCurrentFileLocked()
        mode = .idle
        rxBuffer.removeAll()
        uploadQueue.removeAll()
        let wasActive = state.isActive
        state = .idle
        lock.unlock()

        if wasActive {
            onSendToRemote?(Self.cancelSequence)
            onStateChange?(.idle)
        }
    }

    // MARK: - Download Flow (`sz` on remote -> Mac)

    private func beginDownloadSession() {
        updateState(ZmodemTransferState(
            isActive: true,
            direction: .download,
            filename: "",
            bytesTransferred: 0,
            totalBytes: 0,
            statusMessage: "Zmodem (sz)"
        ))
        // Send ZRINIT acknowledging we can receive files
        sendHexHeader(type: Self.ZRINIT, flags: [0, 0, 0, 0x23])
        pumpActiveSession()
    }

    // MARK: - Upload Flow (`rz` on remote -> Mac sends files)

    private func beginUploadSession() {
        updateState(ZmodemTransferState(
            isActive: true,
            direction: .upload,
            filename: "",
            bytesTransferred: 0,
            totalBytes: 0,
            statusMessage: "Zmodem (rz)"
        ))

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = true
            panel.prompt = "Send via Zmodem (rz)"
            if panel.runModal() == .OK, !panel.urls.isEmpty {
                self.lock.lock()
                self.uploadQueue = panel.urls
                self.uploadCancelled = false
                self.lock.unlock()
                self.sendNextUploadFile()
            } else {
                self.cancel()
            }
        }
    }

    private func sendNextUploadFile() {
        lock.lock()
        guard !uploadCancelled else {
            lock.unlock()
            return
        }
        guard !uploadQueue.isEmpty else {
            // All files uploaded -> send ZFIN
            mode = .idle
            lock.unlock()
            sendHexHeader(type: Self.ZFIN, flags: [0, 0, 0, 0])
            updateState(.idle)
            return
        }
        let nextURL = uploadQueue.removeFirst()
        guard let fileData = try? Data(contentsOf: nextURL) else {
            lock.unlock()
            sendNextUploadFile()
            return
        }
        currentUploadURL = nextURL
        currentUploadData = fileData
        mode = .uploadingWaitZRPOS
        let fname = nextURL.lastPathComponent
        let total = Int64(fileData.count)
        lock.unlock()

        updateState(ZmodemTransferState(
            isActive: true,
            direction: .upload,
            filename: fname,
            bytesTransferred: 0,
            totalBytes: total,
            statusMessage: fname
        ))

        // Send ZFILE binary header + ZFILE data subpacket ("filename\0size\0")
        sendBinary16Header(type: Self.ZFILE, flags: [0, 0, 0, 0])
        var meta = Data(fname.utf8)
        meta.append(0x00)
        meta.append(Data("\(fileData.count) 0 0 0 1 \(fileData.count)".utf8))
        meta.append(0x00)
        sendDataSubpacket(meta, frameEnd: Self.ZCRCW)
    }

    private func streamUploadFile(fromOffset offset: Int) {
        lock.lock()
        guard let fileData = currentUploadData, let fileURL = currentUploadURL else {
            lock.unlock()
            return
        }
        let fname = fileURL.lastPathComponent
        let total = Int64(fileData.count)
        mode = .uploadingWaitNextZRINIT
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let pos = max(0, min(offset, fileData.count))
            let posFlags: [UInt8] = [
                UInt8(pos & 0xFF),
                UInt8((pos >> 8) & 0xFF),
                UInt8((pos >> 16) & 0xFF),
                UInt8((pos >> 24) & 0xFF)
            ]
            self.sendBinary16Header(type: Self.ZDATA, flags: posFlags)

            let chunkSize = 1024
            var cursor = pos
            while cursor < fileData.count {
                self.lock.lock()
                let cancelled = self.uploadCancelled
                self.lock.unlock()
                if cancelled { return }

                let end = min(cursor + chunkSize, fileData.count)
                let chunk = fileData.subdata(in: cursor..<end)
                let isLast = (end >= fileData.count)
                self.sendDataSubpacket(chunk, frameEnd: isLast ? Self.ZCRCE : Self.ZCRCG)
                cursor = end

                self.updateState(ZmodemTransferState(
                    isActive: true,
                    direction: .upload,
                    filename: fname,
                    bytesTransferred: Int64(cursor),
                    totalBytes: total,
                    statusMessage: fname
                ))
            }

            let eofPos = fileData.count
            let eofFlags: [UInt8] = [
                UInt8(eofPos & 0xFF),
                UInt8((eofPos >> 8) & 0xFF),
                UInt8((eofPos >> 16) & 0xFF),
                UInt8((eofPos >> 24) & 0xFF)
            ]
            self.sendBinary16Header(type: Self.ZEOF, flags: eofFlags)
        }
    }

    // MARK: - Protocol State Machine Pump

    private func pumpActiveSession() {
        while true {
            lock.lock()
            let currentMode = mode
            // Check for 5 consecutive CAN bytes (remote cancel)
            if rxBuffer.range(of: Data([0x18, 0x18, 0x18, 0x18, 0x18])) != nil {
                cleanupCurrentFileLocked()
                mode = .idle
                rxBuffer.removeAll()
                state = .idle
                lock.unlock()
                onStateChange?(.idle)
                return
            }

            switch currentMode {
            case .idle, .uploadingSelectFiles:
                lock.unlock()
                return

            case .downloadingWaitHeader, .uploadingWaitZRPOS, .uploadingWaitNextZRINIT:
                guard let (frameType, flags, consumed) = Self.parseHeader(from: rxBuffer) else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeSubrange(0..<consumed)

                if currentMode == .uploadingWaitZRPOS {
                    if frameType == Self.ZRPOS {
                        let offset = Int(flags[0]) | (Int(flags[1]) << 8) | (Int(flags[2]) << 16) | (Int(flags[3]) << 24)
                        lock.unlock()
                        streamUploadFile(fromOffset: offset)
                        return
                    } else if frameType == Self.ZSKIP {
                        lock.unlock()
                        sendNextUploadFile()
                        continue
                    } else {
                        lock.unlock()
                        continue
                    }
                }

                if currentMode == .uploadingWaitNextZRINIT {
                    if frameType == Self.ZRINIT {
                        lock.unlock()
                        sendNextUploadFile()
                        return
                    } else {
                        lock.unlock()
                        continue
                    }
                }

                // Downloading state machine
                switch frameType {
                case Self.ZRQINIT:
                    lock.unlock()
                    sendHexHeader(type: Self.ZRINIT, flags: [0, 0, 0, 0x23])
                case Self.ZFILE:
                    mode = .downloadingZFileData
                    lock.unlock()
                case Self.ZDATA:
                    mode = .downloadingZData
                    lock.unlock()
                case Self.ZEOF:
                    cleanupCurrentFileLocked()
                    lock.unlock()
                    sendHexHeader(type: Self.ZRINIT, flags: [0, 0, 0, 0x23])
                case Self.ZFIN:
                    cleanupCurrentFileLocked()
                    mode = .idle
                    rxBuffer.removeAll()
                    state = .idle
                    lock.unlock()
                    sendHexHeader(type: Self.ZFIN, flags: [0, 0, 0, 0])
                    onSendToRemote?(Data("OO".utf8))
                    onStateChange?(.idle)
                    return
                default:
                    lock.unlock()
                }

            case .downloadingZFileData:
                guard let (payload, _, consumed) = Self.parseDataSubpacket(from: rxBuffer, isCRC32: false) else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeSubrange(0..<consumed)
                let (name, size) = Self.parseZFilePayload(payload)
                currentFileName = name
                currentFileSize = size
                currentBytesReceived = 0
                openDownloadFileLocked(name: name)
                mode = .downloadingWaitHeader
                let newState = ZmodemTransferState(
                    isActive: true,
                    direction: .download,
                    filename: name,
                    bytesTransferred: 0,
                    totalBytes: size,
                    statusMessage: name
                )
                state = newState
                lock.unlock()
                onStateChange?(newState)
                // Tell remote to start from offset 0
                sendHexHeader(type: Self.ZRPOS, flags: [0, 0, 0, 0])

            case .downloadingZData:
                guard let (payload, frameEnd, consumed) = Self.parseDataSubpacket(from: rxBuffer, isCRC32: false) else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeSubrange(0..<consumed)
                if !payload.isEmpty {
                    currentFileHandle?.write(payload)
                    currentBytesReceived += Int64(payload.count)
                }
                let updated = ZmodemTransferState(
                    isActive: true,
                    direction: .download,
                    filename: currentFileName,
                    bytesTransferred: currentBytesReceived,
                    totalBytes: currentFileSize,
                    statusMessage: currentFileName
                )
                state = updated

                if frameEnd == Self.ZCRCE || frameEnd == Self.ZCRCW {
                    mode = .downloadingWaitHeader
                }
                let needAck = (frameEnd == Self.ZCRCQ || frameEnd == Self.ZCRCW)
                let ackPos = Int(currentBytesReceived)
                lock.unlock()
                onStateChange?(updated)

                if needAck {
                    let posFlags: [UInt8] = [
                        UInt8(ackPos & 0xFF),
                        UInt8((ackPos >> 8) & 0xFF),
                        UInt8((ackPos >> 16) & 0xFF),
                        UInt8((ackPos >> 24) & 0xFF)
                    ]
                    sendHexHeader(type: Self.ZACK, flags: posFlags)
                }
            }
        }
    }

    private func openDownloadFileLocked(name: String) {
        cleanupCurrentFileLocked()
        let downloadsDir = downloadDirURL ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let safeName = URL(fileURLWithPath: name).lastPathComponent
        var destURL = downloadsDir.appendingPathComponent(safeName.isEmpty ? "zmodem_file" : safeName)
        var counter = 1
        while FileManager.default.fileExists(atPath: destURL.path) {
            let ext = destURL.pathExtension
            let stem = destURL.deletingPathExtension().lastPathComponent
            let candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            destURL = downloadsDir.appendingPathComponent(candidate)
            counter += 1
        }
        FileManager.default.createFile(atPath: destURL.path, contents: nil)
        currentFileURL = destURL
        currentFileHandle = try? FileHandle(forWritingTo: destURL)
    }

    private func cleanupCurrentFileLocked() {
        try? currentFileHandle?.close()
        currentFileHandle = nil
    }

    private func updateState(_ newState: ZmodemTransferState) {
        lock.lock()
        state = newState
        lock.unlock()
        onStateChange?(newState)
    }

    // MARK: - Frame Encoding & Decoding Helpers (Public for Unit Testing)

    public static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0
        for b in bytes {
            crc ^= UInt16(b) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }

    public static func zdleEscape(_ data: Data) -> Data {
        var out = Data()
        out.reserveCapacity(data.count + 16)
        for b in data {
            switch b {
            case 0x18, 0x10, 0x90, 0x11, 0x91, 0x13, 0x93:
                out.append(Self.ZDLE)
                out.append(b ^ 0x40)
            default:
                out.append(b)
            }
        }
        return out
    }

    public static func parseZFilePayload(_ data: Data) -> (name: String, size: Int64) {
        guard let nulIdx = data.firstIndex(of: 0) else {
            let name = String(data: data, encoding: .utf8) ?? "download"
            return (name, 0)
        }
        let nameData = data.prefix(upTo: nulIdx)
        let name = String(data: nameData, encoding: .utf8) ?? "download"
        let restStart = data.index(after: nulIdx)
        var size: Int64 = 0
        if restStart < data.endIndex {
            let metaSlice = data.suffix(from: restStart)
            let metaEnd = metaSlice.firstIndex(of: 0) ?? metaSlice.endIndex
            if let metaStr = String(data: metaSlice.prefix(upTo: metaEnd), encoding: .utf8) {
                if let firstToken = metaStr.split(separator: " ").first, let parsed = Int64(firstToken) {
                    size = parsed
                }
            }
        }
        return (name, size)
    }

    private func sendHexHeader(type: UInt8, flags: [UInt8]) {
        let headerBytes = [type, flags[0], flags[1], flags[2], flags[3]]
        let crc = Self.crc16(headerBytes)
        let all = headerBytes + [UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)]
        var out = Data([Self.ZPAD, Self.ZPAD, Self.ZDLE, Self.ZHEX])
        for b in all {
            out.append(contentsOf: String(format: "%02x", b).utf8)
        }
        out.append(contentsOf: [0x0D, 0x0A])
        if type != Self.ZFIN && type != Self.ZACK {
            out.append(0x11) // XON
        }
        onSendToRemote?(out)
    }

    private func sendBinary16Header(type: UInt8, flags: [UInt8]) {
        let headerBytes = [type, flags[0], flags[1], flags[2], flags[3]]
        let crc = Self.crc16(headerBytes)
        let all = Data(headerBytes + [UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)])
        var out = Data([Self.ZPAD, Self.ZDLE, Self.ZBIN])
        out.append(Self.zdleEscape(all))
        onSendToRemote?(out)
    }

    private func sendDataSubpacket(_ payload: Data, frameEnd: UInt8) {
        var out = Self.zdleEscape(payload)
        out.append(Self.ZDLE)
        out.append(frameEnd)
        var crcInput = [UInt8](payload)
        crcInput.append(frameEnd)
        let crc = Self.crc16(crcInput)
        let crcData = Data([UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)])
        out.append(Self.zdleEscape(crcData))
        if frameEnd == Self.ZCRCW {
            out.append(0x11) // XON
        }
        onSendToRemote?(out)
    }

    public static func parseHeader(from data: Data) -> (type: UInt8, flags: [UInt8], consumed: Int)? {
        let bytes = [UInt8](data)
        var idx = 0
        while idx + 3 < bytes.count {
            if bytes[idx] == ZPAD && bytes[idx + 1] == ZDLE {
                let kind = bytes[idx + 2]
                if kind == ZHEX {
                    // Need 14 hex chars after ZHEX
                    guard idx + 3 + 14 <= bytes.count else { return nil }
                    var decoded: [UInt8] = []
                    for i in stride(from: 0, to: 14, by: 2) {
                        let hi = bytes[idx + 3 + i]
                        let lo = bytes[idx + 3 + i + 1]
                        guard let h = hexVal(hi), let l = hexVal(lo) else { return nil }
                        decoded.append((h << 4) | l)
                    }
                    var endIdx = idx + 3 + 14
                    while endIdx < bytes.count && (bytes[endIdx] == 0x0D || bytes[endIdx] == 0x0A || bytes[endIdx] == 0x11 || bytes[endIdx] == 0x8A) {
                        endIdx += 1
                    }
                    return (decoded[0], Array(decoded[1...4]), endIdx)
                } else if kind == ZBIN || kind == ZBIN32 {
                    let needed = (kind == ZBIN) ? 7 : 9 // 5 header bytes + 2 or 4 CRC bytes
                    var cursor = idx + 3
                    var decoded: [UInt8] = []
                    while decoded.count < needed && cursor < bytes.count {
                        let b = bytes[cursor]
                        if b == ZDLE {
                            guard cursor + 1 < bytes.count else { return nil }
                            decoded.append(bytes[cursor + 1] ^ 0x40)
                            cursor += 2
                        } else {
                            decoded.append(b)
                            cursor += 1
                        }
                    }
                    guard decoded.count == needed else { return nil }
                    return (decoded[0], Array(decoded[1...4]), cursor)
                }
            }
            idx += 1
        }
        return nil
    }

    public static func parseDataSubpacket(from data: Data, isCRC32: Bool) -> (payload: Data, frameEnd: UInt8, consumed: Int)? {
        let bytes = [UInt8](data)
        var out: [UInt8] = []
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == ZDLE {
                guard i + 1 < bytes.count else { return nil }
                let next = bytes[i + 1]
                if next == ZCRCE || next == ZCRCG || next == ZCRCQ || next == ZCRCW {
                    // Skip 2 (or 4) ZDLE-escaped CRC bytes
                    let crcCount = isCRC32 ? 4 : 2
                    var cursor = i + 2
                    var gotCRC = 0
                    while gotCRC < crcCount && cursor < bytes.count {
                        if bytes[cursor] == ZDLE {
                            guard cursor + 1 < bytes.count else { return nil }
                            cursor += 2
                        } else {
                            cursor += 1
                        }
                        gotCRC += 1
                    }
                    guard gotCRC == crcCount else { return nil }
                    if next == ZCRCW && cursor < bytes.count && bytes[cursor] == 0x11 {
                        cursor += 1
                    }
                    return (Data(out), next, cursor)
                } else {
                    out.append(next ^ 0x40)
                    i += 2
                }
            } else {
                out.append(b)
                i += 1
            }
        }
        return nil
    }

    private static func hexVal(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 65...70: return c - 55
        case 97...102: return c - 87
        default: return nil
        }
    }
}
