import Foundation

public enum ProfileType: String, Codable, CaseIterable, Sendable {
    case local
    case ssh
    case telnet
    case serial

    public var displayName: String {
        switch self {
        case .local: return "Local Shell"
        case .ssh: return "SSH"
        case .telnet: return "Telnet"
        case .serial: return "Serial"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .local: return "terminal"
        case .ssh: return "network"
        case .telnet: return "globe"
        case .serial: return "cable.connector"
        }
    }
}

public enum SSHAuthMethod: String, Codable, CaseIterable, Sendable {
    case auto
    case password
    case publicKey
    case agent
    case keyboardInteractive

    public var displayName: String {
        switch self {
        case .auto: return "Auto (Agent / Key / Password)"
        case .password: return "Password"
        case .publicKey: return "Private Key"
        case .agent: return "SSH Agent"
        case .keyboardInteractive: return "Keyboard Interactive"
        }
    }
}

public enum PortForwardType: String, Codable, CaseIterable, Sendable {
    case local
    case remote
    case dynamic

    public var displayName: String {
        switch self {
        case .local: return "Local (-L)"
        case .remote: return "Remote (-R)"
        case .dynamic: return "Dynamic SOCKS (-D)"
        }
    }
}

public struct PortForwardConfig: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var type: PortForwardType
    public var bindAddress: String
    public var bindPort: Int
    public var targetAddress: String
    public var targetPort: Int
    public var description: String

    public init(
        id: UUID = UUID(),
        type: PortForwardType = .local,
        bindAddress: String = "127.0.0.1",
        bindPort: Int = 8080,
        targetAddress: String = "127.0.0.1",
        targetPort: Int = 80,
        description: String = ""
    ) {
        self.id = id
        self.type = type
        self.bindAddress = bindAddress
        self.bindPort = bindPort
        self.targetAddress = targetAddress
        self.targetPort = targetPort
        self.description = description
    }
}

public struct LoginScript: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var expect: String
    public var send: String
    public var isRegex: Bool
    public var optional: Bool

    public init(
        id: UUID = UUID(),
        expect: String = "",
        send: String = "",
        isRegex: Bool = false,
        optional: Bool = false
    ) {
        self.id = id
        self.expect = expect
        self.send = send
        self.isRegex = isRegex
        self.optional = optional
    }
}

public struct LocalProfileOptions: Codable, Equatable, Hashable, Sendable {
    public var command: String
    public var args: [String]
    public var cwd: String
    public var env: [String: String]

    public init(
        command: String = "/bin/zsh",
        args: [String] = ["-l"],
        cwd: String = "",
        env: [String: String] = [:]
    ) {
        self.command = command
        self.args = args
        self.cwd = cwd
        self.env = env
    }
}

public struct SSHProfileOptions: Codable, Equatable, Hashable, Sendable {
    public var host: String
    public var port: Int
    public var user: String
    public var authMethod: SSHAuthMethod
    public var privateKeyPaths: [String]
    public var jumpHost: String
    public var agentForward: Bool
    public var x11Forward: Bool
    public var keepaliveInterval: Int
    public var keepaliveCountMax: Int
    public var readyTimeout: Int
    public var forwardedPorts: [PortForwardConfig]
    public var scripts: [LoginScript]
    public var skipBanner: Bool
    public var sshConfigHostAlias: String?
    public var customArgs: [String]

    public init(
        host: String = "",
        port: Int = 22,
        user: String = NSUserName(),
        authMethod: SSHAuthMethod = .auto,
        privateKeyPaths: [String] = [],
        jumpHost: String = "",
        agentForward: Bool = false,
        x11Forward: Bool = false,
        keepaliveInterval: Int = 30,
        keepaliveCountMax: Int = 3,
        readyTimeout: Int = 20,
        forwardedPorts: [PortForwardConfig] = [],
        scripts: [LoginScript] = [],
        skipBanner: Bool = false,
        sshConfigHostAlias: String? = nil,
        customArgs: [String] = []
    ) {
        self.host = host
        self.port = port
        self.user = user
        self.authMethod = authMethod
        self.privateKeyPaths = privateKeyPaths
        self.jumpHost = jumpHost
        self.agentForward = agentForward
        self.x11Forward = x11Forward
        self.keepaliveInterval = keepaliveInterval
        self.keepaliveCountMax = keepaliveCountMax
        self.readyTimeout = readyTimeout
        self.forwardedPorts = forwardedPorts
        self.scripts = scripts
        self.skipBanner = skipBanner
        self.sshConfigHostAlias = sshConfigHostAlias
        self.customArgs = customArgs
    }
}

public struct TelnetProfileOptions: Codable, Equatable, Hashable, Sendable {
    public var host: String
    public var port: Int
    public var inputMode: SerialIOMode
    public var outputMode: SerialIOMode
    public var scripts: [LoginScript]

    public init(
        host: String = "",
        port: Int = 23,
        inputMode: SerialIOMode = .text,
        outputMode: SerialIOMode = .text,
        scripts: [LoginScript] = []
    ) {
        self.host = host
        self.port = port
        self.inputMode = inputMode
        self.outputMode = outputMode
        self.scripts = scripts
    }
}

public enum SerialParity: String, Codable, CaseIterable, Sendable {
    case none, even, odd
}

public enum SerialIOMode: String, Codable, CaseIterable, Sendable {
    case text
    case hex
    case readline
}

public enum SerialNewlineMode: String, Codable, CaseIterable, Sendable {
    case cr = "CR"
    case lf = "LF"
    case crlf = "CRLF"
    case none = "None"

    public var bytes: Data {
        switch self {
        case .cr: return Data([0x0D])
        case .lf: return Data([0x0A])
        case .crlf: return Data([0x0D, 0x0A])
        case .none: return Data()
        }
    }
}

public struct SerialProfileOptions: Codable, Equatable, Hashable, Sendable {
    public var portPath: String
    public var baudRate: Int
    public var dataBits: Int
    public var stopBits: Int
    public var parity: SerialParity
    public var rtscts: Bool
    public var xon: Bool
    public var xoff: Bool
    public var localEcho: Bool
    public var inputMode: SerialIOMode
    public var outputMode: SerialIOMode
    public var newlineMode: SerialNewlineMode

    public init(
        portPath: String = "/dev/cu.usbserial",
        baudRate: Int = 115200,
        dataBits: Int = 8,
        stopBits: Int = 1,
        parity: SerialParity = .none,
        rtscts: Bool = false,
        xon: Bool = false,
        xoff: Bool = false,
        localEcho: Bool = false,
        inputMode: SerialIOMode = .text,
        outputMode: SerialIOMode = .text,
        newlineMode: SerialNewlineMode = .cr
    ) {
        self.portPath = portPath
        self.baudRate = baudRate
        self.dataBits = dataBits
        self.stopBits = stopBits
        self.parity = parity
        self.rtscts = rtscts
        self.xon = xon
        self.xoff = xoff
        self.localEcho = localEcho
        self.inputMode = inputMode
        self.outputMode = outputMode
        self.newlineMode = newlineMode
    }

    public static let standardBaudRates: [Int] = [
        300, 1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400, 460800, 921600
    ]
}

public struct ProfileGroup: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var color: String?

    public init(id: String = UUID().uuidString, name: String, color: String? = nil) {
        self.id = id
        self.name = name
        self.color = color
    }
}

public struct Profile: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var type: ProfileType
    public var name: String
    public var groupID: String?
    public var icon: String?
    public var color: String?
    public var isBuiltin: Bool
    public var disableDynamicTitle: Bool
    public var localOptions: LocalProfileOptions?
    public var sshOptions: SSHProfileOptions?
    public var telnetOptions: TelnetProfileOptions?
    public var serialOptions: SerialProfileOptions?

    public init(
        id: String = UUID().uuidString,
        type: ProfileType,
        name: String,
        groupID: String? = nil,
        icon: String? = nil,
        color: String? = nil,
        isBuiltin: Bool = false,
        disableDynamicTitle: Bool = false,
        localOptions: LocalProfileOptions? = nil,
        sshOptions: SSHProfileOptions? = nil,
        telnetOptions: TelnetProfileOptions? = nil,
        serialOptions: SerialProfileOptions? = nil
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.groupID = groupID
        self.icon = icon
        self.color = color
        self.isBuiltin = isBuiltin
        self.disableDynamicTitle = disableDynamicTitle
        self.localOptions = localOptions
        self.sshOptions = sshOptions
        self.telnetOptions = telnetOptions
        self.serialOptions = serialOptions
    }

    public var subtitle: String {
        switch type {
        case .local:
            return localOptions?.command ?? "/bin/zsh"
        case .ssh:
            guard let opts = sshOptions else { return "SSH" }
            let portSuffix = opts.port == 22 ? "" : ":\(opts.port)"
            return "\(opts.user)@\(opts.host)\(portSuffix)"
        case .telnet:
            guard let opts = telnetOptions else { return "Telnet" }
            return "\(opts.host):\(opts.port)"
        case .serial:
            guard let opts = serialOptions else { return "Serial" }
            return "\(opts.portPath) @ \(opts.baudRate)"
        }
    }

    public var resolvedSymbol: String {
        icon ?? type.sfSymbol
    }

    /// Discovers installed macOS shells automatically (matching tabby-local)
    public static func discoverBuiltinLocalProfiles() -> [Profile] {
        var profiles: [Profile] = []
        let userShell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let userShellName = URL(fileURLWithPath: userShell).lastPathComponent
        profiles.append(
            Profile(
                id: "builtin:local:default",
                type: .local,
                name: "Default Shell (\(userShellName))",
                icon: "terminal.fill",
                isBuiltin: true,
                localOptions: LocalProfileOptions(command: userShell, args: ["-l"])
            )
        )

        var candidates: [(String, String)] = [
            ("Zsh", "/bin/zsh"),
            ("Bash", "/bin/bash"),
            ("Fish (Homebrew)", "/opt/homebrew/bin/fish"),
            ("Zsh (Homebrew)", "/opt/homebrew/bin/zsh"),
            ("Bash (Homebrew)", "/opt/homebrew/bin/bash"),
            ("Nushell", "/opt/homebrew/bin/nu"),
            ("POSIX sh", "/bin/sh")
        ]

        if let etcShells = try? String(contentsOfFile: "/etc/shells", encoding: .utf8) {
            for line in etcShells.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                if !candidates.contains(where: { $0.1 == trimmed }) {
                    let name = URL(fileURLWithPath: trimmed).lastPathComponent
                    candidates.append((name.capitalized, trimmed))
                }
            }
        }

        let fm = FileManager.default
        var seenPaths: Set<String> = [userShell]
        for (name, path) in candidates {
            if seenPaths.contains(path) { continue }
            if fm.isExecutableFile(atPath: path) {
                seenPaths.insert(path)
                profiles.append(
                    Profile(
                        id: "builtin:local:\(path)",
                        type: .local,
                        name: name,
                        icon: "terminal",
                        isBuiltin: true,
                        localOptions: LocalProfileOptions(command: path, args: ["-l"])
                    )
                )
            }
        }
        return profiles
    }
}
