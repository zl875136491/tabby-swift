import Foundation
import Network
import TabbyCore

public final class TelnetSession: TerminalSession, @unchecked Sendable {
    public let profile: Profile
    public private(set) var state: SessionState = .idle {
        didSet { onStateChange?(state) }
    }

    public var onData: ((Data) -> Void)?
    public var onStateChange: ((SessionState) -> Void)?

    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "com.tabbyswift.telnet", qos: .userInteractive)
    private var cols: Int = 80
    private var rows: Int = 24
    private var nawsEnabled = false

    // RFC 854 Telnet protocol constants
    private let IAC: UInt8  = 255
    private let DONT: UInt8 = 254
    private let DO: UInt8   = 253
    private let WONT: UInt8 = 252
    private let WILL: UInt8 = 251
    private let SB: UInt8   = 250
    private let SE: UInt8   = 240

    private let OPT_ECHO: UInt8  = 1
    private let OPT_SGA: UInt8   = 3
    private let OPT_TTYPE: UInt8 = 24
    private let OPT_NAWS: UInt8  = 31

    public init(profile: Profile) {
        self.profile = profile
    }

    deinit {
        close()
    }

    public func start(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows

        guard let opts = profile.telnetOptions, !opts.host.isEmpty else {
            state = .failed(message: "Missing Telnet host.")
            return
        }
        guard let port = NWEndpoint.Port(rawValue: UInt16(max(1, min(65535, opts.port)))) else {
            state = .failed(message: "Invalid Telnet port.")
            return
        }

        state = .connecting
        let conn = NWConnection(host: NWEndpoint.Host(opts.host), port: port, using: .tcp)
        self.connection = conn

        conn.stateUpdateHandler = { [weak self] nwState in
            guard let self else { return }
            switch nwState {
            case .ready:
                self.state = .running
                self.receiveLoop()
            case .failed(let error):
                self.state = .failed(message: error.localizedDescription)
            case .cancelled:
                if self.state.isAlive {
                    self.state = .closed(exitCode: 0)
                }
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                let cleaned = self.processTelnetBytes(data)
                if !cleaned.isEmpty {
                    self.onData?(cleaned)
                }
            }
            if isComplete || error != nil {
                self.state = .closed(exitCode: 0)
                return
            }
            self.receiveLoop()
        }
    }

    private func processTelnetBytes(_ data: Data) -> Data {
        var out = Data()
        out.reserveCapacity(data.count)
        let bytes = [UInt8](data)
        var i = 0
        while i < bytes.count {
            if bytes[i] == IAC && i + 1 < bytes.count {
                let cmd = bytes[i + 1]
                if cmd == IAC {
                    out.append(IAC)
                    i += 2
                } else if (cmd == DO || cmd == DONT || cmd == WILL || cmd == WONT) && i + 2 < bytes.count {
                    let opt = bytes[i + 2]
                    handleNegotiation(cmd: cmd, option: opt)
                    i += 3
                } else if cmd == SB {
                    // Find IAC SE
                    var j = i + 2
                    while j + 1 < bytes.count && !(bytes[j] == IAC && bytes[j + 1] == SE) {
                        j += 1
                    }
                    if i + 3 < bytes.count && bytes[i + 2] == OPT_TTYPE && bytes[i + 3] == 1 {
                        // Send TTYPE IS xterm-256color
                        var reply = Data([IAC, SB, OPT_TTYPE, 0])
                        reply.append(Data("xterm-256color".utf8))
                        reply.append(contentsOf: [IAC, SE])
                        sendRaw(reply)
                    }
                    i = min(bytes.count, j + 2)
                } else {
                    i += 2
                }
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return out
    }

    private func handleNegotiation(cmd: UInt8, option: UInt8) {
        switch cmd {
        case DO:
            if option == OPT_NAWS {
                nawsEnabled = true
                sendRaw(Data([IAC, WILL, OPT_NAWS]))
                sendWindowSize()
            } else if option == OPT_TTYPE || option == OPT_SGA {
                sendRaw(Data([IAC, WILL, option]))
            } else {
                sendRaw(Data([IAC, WONT, option]))
            }
        case WILL:
            if option == OPT_ECHO || option == OPT_SGA {
                sendRaw(Data([IAC, DO, option]))
            } else {
                sendRaw(Data([IAC, DONT, option]))
            }
        default:
            break
        }
    }

    private func sendWindowSize() {
        guard nawsEnabled else { return }
        let c = UInt16(max(1, min(65535, cols)))
        let r = UInt16(max(1, min(65535, rows)))
        let payload = Data([
            IAC, SB, OPT_NAWS,
            UInt8((c >> 8) & 0xFF), UInt8(c & 0xFF),
            UInt8((r >> 8) & 0xFF), UInt8(r & 0xFF),
            IAC, SE
        ])
        sendRaw(payload)
    }

    private func sendRaw(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    public func write(_ data: Data) {
        // Escape 0xFF as 0xFF 0xFF per RFC 854
        var escaped = Data()
        escaped.reserveCapacity(data.count)
        for b in data {
            escaped.append(b)
            if b == IAC { escaped.append(IAC) }
        }
        sendRaw(escaped)
    }

    public func resize(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
        sendWindowSize()
    }

    public func close() {
        connection?.cancel()
        connection = nil
        if state.isAlive {
            state = .closed(exitCode: 0)
        }
    }

    public func currentWorkingDirectory() -> String? { nil }
}
