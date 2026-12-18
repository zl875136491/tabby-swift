import SwiftUI
import AppKit
import TabbyCore

public struct TerminalViewRepresentable: NSViewRepresentable {
    @ObservedObject public var controller: TerminalController
    public var colorScheme: TerminalColorScheme
    public var terminalConfig: TerminalConfig
    public var opacity: Double
    public var isFocused: Bool
    public var onActivate: () -> Void
    public var onSplitRight: () -> Void
    public var onSplitDown: () -> Void
    public var onOpenSearch: () -> Void
    public var onToggleSFTP: () -> Void

    public init(
        controller: TerminalController,
        colorScheme: TerminalColorScheme,
        terminalConfig: TerminalConfig,
        opacity: Double,
        isFocused: Bool,
        onActivate: @escaping () -> Void,
        onSplitRight: @escaping () -> Void,
        onSplitDown: @escaping () -> Void,
        onOpenSearch: @escaping () -> Void,
        onToggleSFTP: @escaping () -> Void
    ) {
        self.controller = controller
        self.colorScheme = colorScheme
        self.terminalConfig = terminalConfig
        self.opacity = opacity
        self.isFocused = isFocused
        self.onActivate = onActivate
        self.onSplitRight = onSplitRight
        self.onSplitDown = onSplitDown
        self.onOpenSearch = onOpenSearch
        self.onToggleSFTP = onToggleSFTP
    }

    public func makeNSView(context: Context) -> NativeTerminalView {
        let view = NativeTerminalView(frame: .zero)
        view.colorScheme = colorScheme
        view.terminalConfig = terminalConfig
        view.backgroundOpacity = CGFloat(opacity)
        view.controller = controller
        view.onActivatePane = onActivate
        view.onSplitRight = onSplitRight
        view.onSplitDown = onSplitDown
        view.onOpenSearch = onOpenSearch
        view.onToggleSFTP = onToggleSFTP

        DispatchQueue.main.async {
            if isFocused {
                view.window?.makeFirstResponder(view)
            }
            if controller.sessionState == .idle {
                view.updateGridSize()
                let (cols, rows) = controller.buffer.withLock { ($0.cols, $0.rows) }
                controller.start(cols: cols, rows: rows)
            }
        }
        return view
    }

    public func updateNSView(_ nsView: NativeTerminalView, context: Context) {
        if nsView.controller !== controller {
            nsView.controller = controller
        }
        nsView.colorScheme = colorScheme
        nsView.terminalConfig = terminalConfig
        nsView.backgroundOpacity = CGFloat(opacity)
        nsView.onActivatePane = onActivate
        nsView.onSplitRight = onSplitRight
        nsView.onSplitDown = onSplitDown
        nsView.onOpenSearch = onOpenSearch
        nsView.onToggleSFTP = onToggleSFTP

        if isFocused, let win = nsView.window, win.firstResponder !== nsView {
            // Only steal focus if user isn't typing in a SwiftUI search box or modal
            if !(win.firstResponder is NSTextView) {
                win.makeFirstResponder(nsView)
            }
        }
    }
}
