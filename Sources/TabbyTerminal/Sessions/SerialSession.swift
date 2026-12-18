import Foundation
import Darwin
import TabbyCore

public final class SerialSession: TerminalSession, @unchecked Sendable {
    public let profile: Profile
    public private(set) var state: SessionState = .idle {
        didSet { onStateChange?(state) }
    }

    public var onData: ((Data) -> Void)?
    public var onStateChange: ((SessionState) -> Void)?

    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private let ioQueue = DispatchQueue(label: "com.tabbyswift.serial.io", qos: .userInteractive)
    private let lock = NSLock()

    public init(profile: Profile) {
        self.profile = profile
    }

    deinit {
        close()
    }

    /// Discovers macOS serial devices (/dev/cu.*)
    public static func availablePorts() -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/dev") else {
            return []
        }
        return entries
            .filter { $0.hasPrefix("cu.") }
            .map { "/dev/\($0)" }
            .sorted()
    }

    public func start(cols: Int, rows: Int) {
        guard let opts = profile.serialOptions, !opts.portPath.isEmpty else {
            state = .failed(message: "Missing serial port path.")
            return
        }

        state = .connecting
        let openFD = Darwin.open(opts.portPath, O_RDWR | O_NOCTTY | O_NONBLOCK)
        if openFD < 0 {
            let err = String(cString: strerror(errno))
            state = .failed(message: "Cannot open \(opts.portPath): \(err)")
            return
        }

        // Configure termios
        var tty = termios()
        if tcgetattr(openFD, &tty) != 0 {
            Darwin.close(openFD)
            state = .failed(message: "tcgetattr failed on \(opts.portPath)")
            return
        }

        cfmakeraw(&tty)
        tty.c_cflag |= tcflag_t(CLOCAL | CREAD)

        // Data bits
        tty.c_cflag &= ~tcflag_t(CSIZE)
        switch opts.dataBits {
        case 5: tty.c_cflag |= tcflag_t(CS5)
        case 6: tty.c_cflag |= tcflag_t(CS6)
        case 7: tty.c_cflag |= tcflag_t(CS7)
        default: tty.c_cflag |= tcflag_t(CS8)
        }

        // Parity
        switch opts.parity {
        case .none:
            tty.c_cflag &= ~tcflag_t(PARENB)
        case .even:
            tty.c_cflag |= tcflag_t(PARENB)
            tty.c_cflag &= ~tcflag_t(PARODD)
        case .odd:
            tty.c_cflag |= tcflag_t(PARENB | PARODD)
        }

        // Stop bits
        if opts.stopBits == 2 {
            tty.c_cflag |= tcflag_t(CSTOPB)
        } else {
            tty.c_cflag &= ~tcflag_t(CSTOPB)
        }

        // Flow control
        if opts.rtscts {
            tty.c_cflag |= tcflag_t(CRTSCTS)
        } else {
            tty.c_cflag &= ~tcflag_t(CRTSCTS)
        }
        if opts.xon { tty.c_iflag |= tcflag_t(IXON) } else { tty.c_iflag &= ~tcflag_t(IXON) }
        if opts.xoff { tty.c_iflag |= tcflag_t(IXOFF) } else { tty.c_iflag &= ~tcflag_t(IXOFF) }

        cfsetspeed(&tty, speed_t(min(opts.baudRate, 230400)))
        tcsetattr(openFD, TCSANOW, &tty)

        // macOS IOSSIOSPEED ioctl for arbitrary baud rates (e.g. 460800, 921600)
        var customSpeed = speed_t(opts.baudRate)
        let IOSSIOSPEED: UInt = 0x80085402
        _ = ioctl(openFD, IOSSIOSPEED, &customSpeed)

        lock.lock()
        self.fd = openFD
        lock.unlock()

        state = .running

        let src = DispatchSource.makeReadSource(fileDescriptor: openFD, queue: ioQueue)
        src.setEventHandler { [weak self] in
            self?.handleRead()
        }
        src.setCancelHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let f = self.fd
            self.fd = -1
            self.lock.unlock()
            if f >= 0 { Darwin.close(f) }
        }
        self.readSource = src
        src.resume()
    }

    private func handleRead() {
        lock.lock()
        let f = fd
        lock.unlock()
        guard f >= 0 else { return }

        var buf = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = Darwin.read(f, &buf, buf.count)
            if n > 0 {
                let raw = Data(bytes: buf, count: n)
                if profile.serialOptions?.outputMode == .hex {
                    let hex = raw.map { String(format: "%02X ", $0) }.joined()
                    onData?(Data(hex.utf8))
                } else {
                    onData?(raw)
                }
            } else if n == 0 {
                close()
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                close()
                return
            }
        }
    }

    public func write(_ data: Data) {
        guard !data.isEmpty else { return }
        let opts = profile.serialOptions
        var toSend = data
        if data == Data([0x0D]), let nl = opts?.newlineMode, nl != .cr {
            toSend = nl.bytes
        }
        if opts?.localEcho == true {
            onData?(toSend)
        }
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let f = self.fd
            self.lock.unlock()
            guard f >= 0 else { return }
            toSend.withUnsafeBytes { ptr in
                guard let base = ptr.baseAddress else { return }
                _ = Darwin.write(f, base, toSend.count)
            }
        }
    }

    public func resize(cols: Int, rows: Int) {}

    public func close() {
        lock.lock()
        let src = readSource
        readSource = nil
        lock.unlock()
        src?.cancel()
        if state.isAlive {
            state = .closed(exitCode: 0)
        }
    }

    public func currentWorkingDirectory() -> String? { nil }
}
