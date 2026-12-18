import Foundation
import Darwin
import TabbyCore

public final class SSHSession: TerminalSession, @unchecked Sendable {
    public let profile: Profile
    public private(set) var state: SessionState = .idle {
        didSet { onStateChange?(state) }
    }

    public var onData: ((Data) -> Void)?
    public var onStateChange: ((SessionState) -> Void)?

    private let password: String?
    private var innerPTY: LocalPTYSession?
    private var askpassScriptURL: URL?

    public init(profile: Profile, password: String? = nil) {
        self.profile = profile
        self.password = password
    }

    deinit {
        cleanupAskpass()
    }

    public func start(cols: Int, rows: Int) {
        guard let opts = profile.sshOptions else {
            state = .failed(message: "Missing SSH configuration.")
            return
        }

        var args: [String] = []
        args.append("-tt") // Force PTY allocation

        if opts.port != 22 {
            args.append(contentsOf: ["-p", "\(opts.port)"])
        }
        if opts.agentForward {
            args.append("-A")
        }
        if opts.x11Forward {
            args.append("-X")
        }
        if !opts.jumpHost.trimmingCharacters(in: .whitespaces).isEmpty {
            args.append(contentsOf: ["-J", opts.jumpHost.trimmingCharacters(in: .whitespaces)])
        }
        for keyPath in opts.privateKeyPaths where !keyPath.isEmpty {
            let expanded = (keyPath as NSString).expandingTildeInPath
            args.append(contentsOf: ["-i", expanded])
        }
        if opts.keepaliveInterval > 0 {
            args.append(contentsOf: ["-o", "ServerAliveInterval=\(opts.keepaliveInterval)"])
            args.append(contentsOf: ["-o", "ServerAliveCountMax=\(max(1, opts.keepaliveCountMax))"])
        }
        if opts.readyTimeout > 0 {
            args.append(contentsOf: ["-o", "ConnectTimeout=\(opts.readyTimeout)"])
        }

        // Port forwards
        for pf in opts.forwardedPorts {
            switch pf.type {
            case .local:
                args.append(contentsOf: ["-L", "\(pf.bindAddress):\(pf.bindPort):\(pf.targetAddress):\(pf.targetPort)"])
            case .remote:
                args.append(contentsOf: ["-R", "\(pf.bindAddress):\(pf.bindPort):\(pf.targetAddress):\(pf.targetPort)"])
            case .dynamic:
                args.append(contentsOf: ["-D", "\(pf.bindAddress):\(pf.bindPort)"])
            }
        }

        args.append(contentsOf: opts.customArgs)

        // Target destination
        if let alias = opts.sshConfigHostAlias, !alias.isEmpty {
            args.append(alias)
        } else {
            let userPrefix = opts.user.isEmpty ? "" : "\(opts.user)@"
            args.append("\(userPrefix)\(opts.host)")
        }

        var extraEnv: [String: String] = [:]
        if let password, !password.isEmpty {
            if let scriptURL = createAskpassScript(password: password) {
                self.askpassScriptURL = scriptURL
                extraEnv["SSH_ASKPASS"] = scriptURL.path
                extraEnv["SSH_ASKPASS_REQUIRE"] = "force"
                extraEnv["DISPLAY"] = ":0"
            }
        }

        let sshExecProfile = Profile(
            id: profile.id,
            type: .local,
            name: profile.name,
            localOptions: LocalProfileOptions(
                command: "/usr/bin/ssh",
                args: args,
                cwd: NSHomeDirectory(),
                env: extraEnv
            )
        )

        let pty = LocalPTYSession(profile: sshExecProfile)
        pty.onData = { [weak self] data in
            self?.onData?(data)
        }
        pty.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.state = newState
            if !newState.isAlive {
                self.cleanupAskpass()
            }
        }
        self.innerPTY = pty
        pty.start(cols: cols, rows: rows)
    }

    public func write(_ data: Data) {
        innerPTY?.write(data)
    }

    public func resize(cols: Int, rows: Int) {
        innerPTY?.resize(cols: cols, rows: rows)
    }

    public func close() {
        innerPTY?.close()
        cleanupAskpass()
    }

    public func currentWorkingDirectory() -> String? {
        nil
    }

    private func createAskpassScript(password: String) -> URL? {
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("tabbyswift-askpass-\(UUID().uuidString).sh")
        let escaped = password.replacingOccurrences(of: "'", with: "'\\''")
        let script = "#!/bin/sh\nprintf '%s\\n' '\(escaped)'\n"
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            chmod(url.path, 0o700)
            return url
        } catch {
            return nil
        }
    }

    private func cleanupAskpass() {
        if let url = askpassScriptURL {
            try? FileManager.default.removeItem(at: url)
            askpassScriptURL = nil
        }
    }
}
