import Foundation
import AppKit
import Combine
import TabbyCore

@MainActor
public final class TerminalController: ObservableObject, Identifiable {
    public let id: UUID
    @Published public var profile: Profile
    @Published public var title: String
    @Published public var currentWorkingDirectory: String?
    @Published public var sessionState: SessionState = .idle
    @Published public var bellFlashCount: Int = 0
    @Published public var isSearchVisible: Bool = false
    @Published public var searchQuery: String = ""
    @Published public var searchCaseSensitive: Bool = false
    @Published public var searchIsRegex: Bool = false
    @Published public var searchMatchCount: Int = 0
    @Published public var activeSearchIndex: Int = 0
    @Published public var isSFTPOpen: Bool = false
    @Published public var isPortForwardsOpen: Bool = false
    @Published public var zmodemState: ZmodemTransferState = .idle

    public let buffer: TerminalBuffer
    public let parser: VTParser
    public let zmodem = ZmodemHandler()
    public private(set) var session: TerminalSession?

    public var onBufferUpdated: (() -> Void)?
    public var onRequestFocus: (() -> Void)?

    private var renderTimer: DispatchSourceTimer?
    private var lastRenderedGeneration: UInt64 = 0
    private var sshPassword: String?

    public init(
        id: UUID = UUID(),
        profile: Profile,
        scrollbackLines: Int = 25_000,
        sshPassword: String? = nil
    ) {
        self.id = id
        self.profile = profile
        self.title = profile.name
        self.sshPassword = sshPassword
        self.buffer = TerminalBuffer(cols: 80, rows: 24, maxScrollback: scrollbackLines)
        self.parser = VTParser(buffer: buffer)
        setupParserCallbacks()
        startRenderCoalescer()
    }

    deinit {
        renderTimer?.cancel()
        session?.close()
    }

    private func setupParserCallbacks() {
        parser.onWriteBack = { [weak self] data in
            self?.session?.write(data)
        }
        parser.onTitleChange = { [weak self] newTitle in
            DispatchQueue.main.async {
                guard let self, !self.profile.disableDynamicTitle, !newTitle.isEmpty else { return }
                self.title = newTitle
            }
        }
        parser.onCWDChange = { [weak self] newCWD in
            DispatchQueue.main.async {
                self?.currentWorkingDirectory = newCWD
            }
        }
        parser.onBell = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                let mode = ConfigService.shared.config.terminal.bell
                switch mode {
                case .off:
                    break
                case .visual:
                    self.bellFlashCount += 1
                case .audible:
                    NSSound.beep()
                }
            }
        }
        parser.onClipboardCopy = { text in
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        parser.onSudoPromptDetected = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                guard ConfigService.shared.config.terminal.autoSudoPassword else { return }
                if let sudoPwd = VaultService.shared.getSecret(type: "sudo:password", key: "sudo") {
                    self.sendText(sudoPwd + "\r")
                }
            }
        }
    }

    /// 120Hz (8.3ms) frame coalescer — decouples PTY throughput from UI redraws for zero lag
    private func startRenderCoalescer() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(8), repeating: .milliseconds(8), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let gen = self.buffer.generation
            if gen != self.lastRenderedGeneration {
                self.lastRenderedGeneration = gen
                self.onBufferUpdated?()
            }
        }
        self.renderTimer = timer
        timer.resume()
    }

    public func start(cols: Int = 80, rows: Int = 24) {
        buffer.withLock {
            buffer.resize(cols: cols, rows: rows)
        }
        let resolvedPassword: String? = {
            if let explicit = sshPassword, !explicit.isEmpty { return explicit }
            if profile.type == .ssh, let opts = profile.sshOptions {
                let key = "\(opts.user)@\(opts.host):\(opts.port)"
                if let vaultPwd = VaultService.shared.getSecret(type: "ssh:password", key: key), !vaultPwd.isEmpty {
                    return vaultPwd
                }
                if let kcPwd = KeychainService.getPassword(account: key), !kcPwd.isEmpty {
                    return kcPwd
                }
            }
            return nil
        }()

        let newSession = TerminalSessionFactory.makeSession(profile: profile, sshPassword: resolvedPassword)
        zmodem.onSendToRemote = { [weak newSession] outData in
            newSession?.write(outData)
        }
        zmodem.onPassThroughToTerminal = { [weak self] passData in
            self?.parser.feed(passData)
        }
        zmodem.onStateChange = { [weak self] newState in
            DispatchQueue.main.async {
                self?.zmodemState = newState
            }
        }
        newSession.onData = { [weak self] data in
            self?.zmodem.processIncoming(data)
        }
        newSession.onStateChange = { [weak self] newState in
            DispatchQueue.main.async {
                self?.sessionState = newState
            }
        }
        self.session = newSession
        newSession.start(cols: cols, rows: rows)
    }

    public func cancelZmodem() {
        zmodem.cancel()
    }

    public func reconnect(password: String? = nil) {
        if let password { self.sshPassword = password }
        session?.close()
        session = nil
        let (cols, rows) = buffer.withLock { (buffer.cols, buffer.rows) }
        buffer.withLock {
            buffer.reset()
        }
        start(cols: cols, rows: rows)
    }

    public func close() {
        renderTimer?.cancel()
        renderTimer = nil
        session?.close()
        session = nil
    }

    public func sendData(_ data: Data) {
        // Snap scrollback to bottom on user input
        buffer.withLock {
            if buffer.scrollOffset > 0 {
                buffer.scrollOffset = 0
                buffer.markDirty()
            }
        }
        session?.write(data)
    }

    public func sendText(_ text: String) {
        sendData(Data(text.utf8))
    }

    public func pasteFromClipboard() {
        guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else { return }
        let bracketed = buffer.withLock { buffer.bracketedPasteMode } && ConfigService.shared.config.terminal.bracketedPaste
        let data = TerminalInputEncoder.encodePaste(str, bracketed: bracketed)
        sendData(data)
    }

    public func copySelection() {
        let text = buffer.withLock { buffer.selectedText() }
        if let text, !text.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    public func clearBuffer() {
        buffer.withLock {
            buffer.clearScrollbackAndScreen()
        }
        onBufferUpdated?()
    }

    public func resize(cols: Int, rows: Int) {
        let changed = buffer.withLock { () -> Bool in
            guard cols != buffer.cols || rows != buffer.rows else { return false }
            buffer.resize(cols: cols, rows: rows)
            return true
        }
        if changed {
            session?.resize(cols: cols, rows: rows)
            onBufferUpdated?()
        }
    }

    public func updateSearch() {
        let matches = buffer.withLock {
            buffer.search(query: searchQuery, caseSensitive: searchCaseSensitive, isRegex: searchIsRegex)
        }
        searchMatchCount = matches.count
        activeSearchIndex = buffer.withLock { buffer.activeSearchMatchIndex }
        if let match = matches.last {
            buffer.withLock { buffer.scrollToRow(match.row) }
        }
        onBufferUpdated?()
    }

    public func nextSearchMatch() {
        buffer.withLock {
            guard !buffer.searchMatches.isEmpty else { return }
            buffer.activeSearchMatchIndex = (buffer.activeSearchMatchIndex + 1) % buffer.searchMatches.count
            let match = buffer.searchMatches[buffer.activeSearchMatchIndex]
            buffer.scrollToRow(match.row)
            activeSearchIndex = buffer.activeSearchMatchIndex
        }
        onBufferUpdated?()
    }

    public func previousSearchMatch() {
        buffer.withLock {
            guard !buffer.searchMatches.isEmpty else { return }
            buffer.activeSearchMatchIndex = (buffer.activeSearchMatchIndex - 1 + buffer.searchMatches.count) % buffer.searchMatches.count
            let match = buffer.searchMatches[buffer.activeSearchMatchIndex]
            buffer.scrollToRow(match.row)
            activeSearchIndex = buffer.activeSearchMatchIndex
        }
        onBufferUpdated?()
    }

    public func closeSearch() {
        isSearchVisible = false
        searchQuery = ""
        searchMatchCount = 0
        buffer.withLock {
            buffer.searchMatches = []
            buffer.markDirty()
        }
        onBufferUpdated?()
    }
}
