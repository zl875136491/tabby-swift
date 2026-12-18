import Foundation
import Darwin
import TabbyCore

public final class LocalPTYSession: TerminalSession, @unchecked Sendable {
    public let profile: Profile
    public private(set) var state: SessionState = .idle {
        didSet { onStateChange?(state) }
    }

    public var onData: ((Data) -> Void)?
    public var onStateChange: ((SessionState) -> Void)?

    private var masterFD: Int32 = -1
    private var childPID: pid_t = -1
    private var readSource: DispatchSourceRead?
    private let ioQueue = DispatchQueue(label: "com.tabbyswift.pty.io", qos: .userInteractive)
    private let stateLock = NSLock()
    private var isClosed = false

    public init(profile: Profile) {
        self.profile = profile
    }

    deinit {
        close()
    }

    public func start(cols: Int, rows: Int) {
        stateLock.lock()
        guard masterFD == -1 else {
            stateLock.unlock()
            return
        }
        isClosed = false
        stateLock.unlock()

        state = .connecting

        let opts = profile.localOptions ?? LocalProfileOptions()
        let executable = opts.command.isEmpty
            ? (ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
            : opts.command
        let args = opts.args
        let workingDir: String = {
            if !opts.cwd.isEmpty {
                let expanded = (opts.cwd as NSString).expandingTildeInPath
                if FileManager.default.fileExists(atPath: expanded) {
                    return expanded
                }
            }
            return NSHomeDirectory()
        }()

        var winSize = winsize(
            ws_row: UInt16(max(2, rows)),
            ws_col: UInt16(max(2, cols)),
            ws_xpixel: 0,
            ws_ypixel: 0
        )

        var termiosSettings = termios()
        termiosSettings.c_iflag = tcflag_t(ICRNL | IXON | IXANY | IMAXBEL | BRKINT | IUTF8)
        termiosSettings.c_oflag = tcflag_t(OPOST | ONLCR)
        termiosSettings.c_cflag = tcflag_t(CREAD | CS8 | HUPCL)
        termiosSettings.c_lflag = tcflag_t(ICANON | ISIG | IEXTEN | ECHO | ECHOE | ECHOK | ECHOKE | ECHOCTL)
        cfsetspeed(&termiosSettings, speed_t(B38400))

        // Build argv & envp BEFORE fork (async-signal-safe)
        let shellName = URL(fileURLWithPath: executable).lastPathComponent
        let isLogin = args.contains("-l") || args.contains("--login")
        let argv0 = isLogin ? "-\(shellName)" : shellName
        let filteredArgs = args.filter { $0 != "-l" && $0 != "--login" }
        let fullArgvStrings = [argv0] + filteredArgs

        var envDict = ProcessInfo.processInfo.environment
        envDict["TERM"] = "xterm-256color"
        envDict["COLORTERM"] = "truecolor"
        envDict["TERM_PROGRAM"] = "TabbySwift"
        envDict["TERM_PROGRAM_VERSION"] = "1.0.0"
        if envDict["LANG"] == nil {
            envDict["LANG"] = "en_US.UTF-8"
        }
        envDict["LC_TERMINAL"] = "TabbySwift"
        for (k, v) in opts.env {
            envDict[k] = v
        }
        let envStrings = envDict.map { "\($0.key)=\($0.value)" }

        let cExec = strdup(executable)
        let cCwd = strdup(workingDir)
        var cArgv: [UnsafeMutablePointer<CChar>?] = fullArgvStrings.map { strdup($0) }
        cArgv.append(nil)
        var cEnvp: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
        cEnvp.append(nil)

        defer {
            free(cExec)
            free(cCwd)
            for ptr in cArgv { free(ptr) }
            for ptr in cEnvp { free(ptr) }
        }

        var fd: Int32 = -1
        let pid = forkpty(&fd, nil, &termiosSettings, &winSize)

        if pid < 0 {
            let err = String(cString: strerror(errno))
            state = .failed(message: "forkpty failed: \(err)")
            return
        }

        if pid == 0 {
            // Child process
            if let cCwd {
                _ = chdir(cCwd)
            }
            // Reset default signals
            signal(SIGPIPE, SIG_DFL)
            signal(SIGINT, SIG_DFL)
            signal(SIGQUIT, SIG_DFL)
            signal(SIGTERM, SIG_DFL)
            signal(SIGCHLD, SIG_DFL)

            if let cExec {
                execve(cExec, &cArgv, &cEnvp)
            }
            _exit(127)
        }

        // Parent process
        stateLock.lock()
        self.masterFD = fd
        self.childPID = pid
        stateLock.unlock()

        // Set non-blocking on master FD
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        state = .running

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler { [weak self] in
            self?.handleReadable()
        }
        source.setCancelHandler { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let fdToClose = self.masterFD
            self.masterFD = -1
            self.stateLock.unlock()
            if fdToClose >= 0 {
                Darwin.close(fdToClose)
            }
        }
        self.readSource = source
        source.resume()
    }

    private func handleReadable() {
        stateLock.lock()
        let fd = masterFD
        stateLock.unlock()
        guard fd >= 0 else { return }

        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            if bytesRead > 0 {
                let data = Data(bytes: buffer, count: bytesRead)
                onData?(data)
            } else if bytesRead == 0 {
                finishProcess()
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }
                finishProcess()
                return
            }
        }
    }

    private func finishProcess() {
        stateLock.lock()
        if isClosed {
            stateLock.unlock()
            return
        }
        isClosed = true
        let pid = childPID
        childPID = -1
        let src = readSource
        readSource = nil
        stateLock.unlock()

        src?.cancel()

        var exitCode: Int32? = nil
        if pid > 0 {
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) > 0 || waitpid(pid, &status, 0) > 0 {
                if (status & 0x7f) == 0 {
                    exitCode = (status >> 8) & 0xff
                } else {
                    exitCode = -(status & 0x7f)
                }
            }
        }
        state = .closed(exitCode: exitCode)
    }

    public func write(_ data: Data) {
        guard !data.isEmpty else { return }
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let fd = self.masterFD
            self.stateLock.unlock()
            guard fd >= 0 else { return }

            data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var totalWritten = 0
                while totalWritten < data.count {
                    let written = Darwin.write(fd, base.advanced(by: totalWritten), data.count - totalWritten)
                    if written > 0 {
                        totalWritten += written
                    } else if errno == EAGAIN || errno == EWOULDBLOCK {
                        usleep(1000)
                    } else {
                        break
                    }
                }
            }
        }
    }

    public func resize(cols: Int, rows: Int) {
        stateLock.lock()
        let fd = masterFD
        stateLock.unlock()
        guard fd >= 0 else { return }

        var winSize = winsize(
            ws_row: UInt16(max(2, rows)),
            ws_col: UInt16(max(2, cols)),
            ws_xpixel: 0,
            ws_ypixel: 0
        )
        _ = ioctl(fd, TIOCSWINSZ, &winSize)
    }

    public func close() {
        stateLock.lock()
        if isClosed {
            stateLock.unlock()
            return
        }
        isClosed = true
        let pid = childPID
        childPID = -1
        let src = readSource
        readSource = nil
        stateLock.unlock()

        src?.cancel()

        if pid > 0 {
            kill(pid, SIGHUP)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
                var status: Int32 = 0
                if waitpid(pid, &status, WNOHANG) == 0 {
                    kill(pid, SIGTERM)
                }
            }
        }
        state = .closed(exitCode: nil)
    }

    public func currentWorkingDirectory() -> String? {
        stateLock.lock()
        let pid = childPID
        stateLock.unlock()
        guard pid > 0 else { return nil }

        var vnodeInfo = proc_vnodepathinfo()
        let size = MemoryLayout<proc_vnodepathinfo>.stride
        let ret = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, Int32(size))
        guard ret == size else { return nil }
        return withUnsafePointer(to: &vnodeInfo.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cStr in
                String(cString: cStr)
            }
        }
    }
}
