import Foundation
import TabbyCore

public enum SessionState: Equatable, Sendable {
    case idle
    case connecting
    case running
    case closed(exitCode: Int32?)
    case failed(message: String)

    public var isAlive: Bool {
        switch self {
        case .connecting, .running: return true
        default: return false
        }
    }
}

public protocol TerminalSession: AnyObject, Sendable {
    var profile: Profile { get }
    var state: SessionState { get }
    var onData: ((Data) -> Void)? { get set }
    var onStateChange: ((SessionState) -> Void)? { get set }

    func start(cols: Int, rows: Int)
    func write(_ data: Data)
    func resize(cols: Int, rows: Int)
    func close()
    func currentWorkingDirectory() -> String?
}

public enum TerminalSessionFactory {
    public static func makeSession(
        profile: Profile,
        sshPassword: String? = nil
    ) -> TerminalSession {
        switch profile.type {
        case .local:
            return LocalPTYSession(profile: profile)
        case .ssh:
            return SSHSession(profile: profile, password: sshPassword)
        case .telnet:
            return TelnetSession(profile: profile)
        case .serial:
            return SerialSession(profile: profile)
        }
    }
}
