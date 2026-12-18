import Foundation
import Darwin
import TabbyCore

public enum PortForwardStatus: Equatable, Sendable {
    case stopped
    case connecting
    case active
    case failed(String)

    public var isRunning: Bool {
        switch self {
        case .active, .connecting: return true
        default: return false
        }
    }
}

public struct ManagedPortForward: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let profileID: String
    public let profileName: String
    public let sshOptions: SSHProfileOptions
    public var config: PortForwardConfig
    public var status: PortForwardStatus
    public var startedAt: Date?
    public var pid: Int32?

    public init(
        id: UUID = UUID(),
        profileID: String,
        profileName: String,
        sshOptions: SSHProfileOptions,
        config: PortForwardConfig,
        status: PortForwardStatus = .stopped,
        startedAt: Date? = nil,
        pid: Int32? = nil
    ) {
        self.id = id
        self.profileID = profileID
        self.profileName = profileName
        self.sshOptions = sshOptions
        self.config = config
        self.status = status
        self.startedAt = startedAt
        self.pid = pid
    }

    public var summaryRoute: String {
        switch config.type {
        case .local:
            return "\(config.bindAddress):\(config.bindPort) → \(config.targetAddress):\(config.targetPort)"
        case .remote:
            return "\(config.targetAddress):\(config.targetPort) ← \(config.bindAddress):\(config.bindPort)"
        case .dynamic:
            return "SOCKS5 \(config.bindAddress):\(config.bindPort)"
        }
    }
}

@MainActor
public final class PortForwardManager: ObservableObject {
    public static let shared = PortForwardManager()

    @Published public private(set) var forwards: [ManagedPortForward] = []

    private var processes: [UUID: Process] = [:]
    private var askpassFiles: [UUID: URL] = [:]

    private init() {}

    public var activeCount: Int {
        forwards.filter { $0.status.isRunning }.count
    }

    @discardableResult
    public func addForward(
        profile: Profile,
        config: PortForwardConfig,
        autoStart: Bool = true
    ) -> ManagedPortForward? {
        guard let opts = profile.sshOptions else { return nil }
        let item = ManagedPortForward(
            profileID: profile.id,
            profileName: profile.name,
            sshOptions: opts,
            config: config,
            status: .stopped
        )
        forwards.append(item)
        if autoStart {
            start(id: item.id)
        }
        return item
    }

    public func syncConfiguredForwards(for profile: Profile) {
        guard let opts = profile.sshOptions, !opts.forwardedPorts.isEmpty else { return }
        for pf in opts.forwardedPorts {
            let exists = forwards.contains {
                $0.profileID == profile.id &&
                $0.config.type == pf.type &&
                $0.config.bindPort == pf.bindPort &&
                $0.config.targetPort == pf.targetPort
            }
            if !exists {
                let item = ManagedPortForward(
                    profileID: profile.id,
                    profileName: profile.name,
                    sshOptions: opts,
                    config: pf,
                    status: .stopped
                )
                forwards.append(item)
            }
        }
    }

    public func start(id: UUID) {
        guard let idx = forwards.firstIndex(where: { $0.id == id }) else { return }
        stopProcess(id: id)

        let item = forwards[idx]
        let opts = item.sshOptions
        let pf = item.config

        var args: [String] = [
            "-N",
            "-T",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "BatchMode=no"
        ]

        if opts.port != 22 {
            args.append(contentsOf: ["-p", "\(opts.port)"])
        }
        if !opts.jumpHost.trimmingCharacters(in: .whitespaces).isEmpty {
            args.append(contentsOf: ["-J", opts.jumpHost.trimmingCharacters(in: .whitespaces)])
        }
        for keyPath in opts.privateKeyPaths where !keyPath.isEmpty {
            args.append(contentsOf: ["-i", (keyPath as NSString).expandingTildeInPath])
        }
        if opts.keepaliveInterval > 0 {
            args.append(contentsOf: ["-o", "ServerAliveInterval=\(opts.keepaliveInterval)"])
            args.append(contentsOf: ["-o", "ServerAliveCountMax=\(max(1, opts.keepaliveCountMax))"])
        }

        switch pf.type {
        case .local:
            args.append(contentsOf: ["-L", "\(pf.bindAddress):\(pf.bindPort):\(pf.targetAddress):\(pf.targetPort)"])
        case .remote:
            args.append(contentsOf: ["-R", "\(pf.bindAddress):\(pf.bindPort):\(pf.targetAddress):\(pf.targetPort)"])
        case .dynamic:
            args.append(contentsOf: ["-D", "\(pf.bindAddress):\(pf.bindPort)"])
        }

        if let alias = opts.sshConfigHostAlias, !alias.isEmpty {
            args.append(alias)
        } else {
            let userPrefix = opts.user.isEmpty ? "" : "\(opts.user)@"
            args.append("\(userPrefix)\(opts.host)")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        proc.arguments = args

        var env = ProcessInfo.processInfo.environment
        let key = "\(opts.user)@\(opts.host):\(opts.port)"
        let pwd = VaultService.shared.getSecret(type: "ssh:password", key: key)
            ?? KeychainService.getPassword(account: key)
        if let pwd, !pwd.isEmpty, let scriptURL = createAskpassScript(password: pwd) {
            askpassFiles[id] = scriptURL
            env["SSH_ASKPASS"] = scriptURL.path
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = ":0"
        }
        proc.environment = env

        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        proc.standardInput = Pipe()

        forwards[idx].status = .connecting

        proc.terminationHandler = { [weak self] p in
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                guard let self else { return }
                self.cleanupAskpass(id: id)
                self.processes.removeValue(forKey: id)
                guard let currentIdx = self.forwards.firstIndex(where: { $0.id == id }) else { return }
                if case .stopped = self.forwards[currentIdx].status {
                    return
                }
                if p.terminationStatus == 0 {
                    self.forwards[currentIdx].status = .stopped
                } else {
                    let msg = errStr.isEmpty ? "Exit code \(p.terminationStatus)" : errStr
                    self.forwards[currentIdx].status = .failed(msg)
                }
                self.forwards[currentIdx].pid = nil
            }
        }

        do {
            try proc.run()
            processes[id] = proc
            forwards[idx].pid = proc.processIdentifier
            forwards[idx].startedAt = Date()

            // If still alive after 1.2s, mark as active
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self,
                      let p = self.processes[id], p.isRunning,
                      let i = self.forwards.firstIndex(where: { $0.id == id }),
                      case .connecting = self.forwards[i].status else { return }
                self.forwards[i].status = .active
            }
        } catch {
            cleanupAskpass(id: id)
            forwards[idx].status = .failed(error.localizedDescription)
        }
    }

    public func stop(id: UUID) {
        if let idx = forwards.firstIndex(where: { $0.id == id }) {
            forwards[idx].status = .stopped
            forwards[idx].pid = nil
        }
        stopProcess(id: id)
    }

    public func restart(id: UUID) {
        stop(id: id)
        start(id: id)
    }

    public func remove(id: UUID) {
        stop(id: id)
        forwards.removeAll { $0.id == id }
    }

    public func stopAll() {
        for item in forwards {
            stop(id: item.id)
        }
    }

    private func stopProcess(id: UUID) {
        if let proc = processes.removeValue(forKey: id) {
            if proc.isRunning {
                proc.terminate()
            }
        }
        cleanupAskpass(id: id)
    }

    private func createAskpassScript(password: String) -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabbyswift-pf-askpass-\(UUID().uuidString).sh")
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

    private func cleanupAskpass(id: UUID) {
        if let url = askpassFiles.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
