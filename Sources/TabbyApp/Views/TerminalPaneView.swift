import SwiftUI
import TabbyCore
import TabbyTerminal

@MainActor
private final class TerminalPaneUIState: ObservableObject {
    @Published var showBellFlash = false
}

struct TerminalPaneView: View {
    @ObservedObject var controller: TerminalController
    @ObservedObject var tabState: SplitTabState
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    let isFocused: Bool
    let showBorder: Bool

    @StateObject private var ui = TerminalPaneUIState()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    // Serial quick-controls bar if Serial profile
                    if controller.profile.type == .serial {
                        serialStatusBar
                    }

                    // CoreText High-Performance Terminal View
                    TerminalViewRepresentable(
                        controller: controller,
                        colorScheme: scheme,
                        terminalConfig: configService.config.terminal,
                        opacity: configService.config.appearance.vibrancy
                            ? min(0.85, configService.config.appearance.opacity)
                            : configService.config.appearance.opacity,
                        isFocused: isFocused && workspace.activeTabID == tabState.id,
                        onActivate: {
                            if tabState.focusedPaneID != controller.id {
                                tabState.focusedPaneID = controller.id
                            }
                        },
                        onSplitRight: {
                            tabState.focusedPaneID = controller.id
                            workspace.splitActivePane(direction: .right)
                        },
                        onSplitDown: {
                            tabState.focusedPaneID = controller.id
                            workspace.splitActivePane(direction: .bottom)
                        },
                        onOpenSearch: {
                            controller.isSearchVisible = true
                        },
                        onToggleSFTP: {
                            controller.isSFTPOpen.toggle()
                        }
                    )

                    // Disconnected / Failed Session Banner
                    if !controller.sessionState.isAlive && controller.sessionState != .idle {
                        sessionEndedBanner
                    }
                }

                // Visual Bell Flash
                if ui.showBellFlash {
                    Color.white.opacity(0.14)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                // Floating Search Bar (⌘-F)
                if controller.isSearchVisible {
                    searchOverlay
                        .padding(10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay {
                if showBorder && isFocused {
                    Rectangle()
                        .stroke(scheme.accentColor.opacity(0.65), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }

            // SFTP Browser Drawer for SSH sessions
            if controller.isSFTPOpen, controller.profile.type == .ssh, let sshOpts = controller.profile.sshOptions {
                Divider().background(scheme.borderSubtle)
                SFTPBrowserView(
                    sshOptions: sshOpts,
                    scheme: scheme,
                    onClose: { controller.isSFTPOpen = false }
                )
                .frame(width: 340)
            }
        }
        .onChange(of: controller.bellFlashCount) { _, _ in
            withAnimation(.easeOut(duration: 0.08)) { ui.showBellFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.easeOut(duration: 0.12)) { ui.showBellFlash = false }
            }
        }
    }

    private var searchOverlay: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.secondary)
                .font(.system(size: 12))

            TextField("Find in terminal...", text: $controller.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .frame(width: 180)
                .onChange(of: controller.searchQuery) { _, _ in
                    controller.updateSearch()
                }
                .onSubmit {
                    controller.nextSearchMatch()
                }

            if !controller.searchQuery.isEmpty {
                Text(controller.searchMatchCount > 0
                     ? "\(controller.activeSearchIndex + 1)/\(controller.searchMatchCount)"
                     : "0/0")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Toggle(isOn: $controller.searchCaseSensitive) {
                Text("Aa").font(.system(size: 11, weight: .semibold, design: .monospaced))
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .onChange(of: controller.searchCaseSensitive) { _, _ in controller.updateSearch() }

            Toggle(isOn: $controller.searchIsRegex) {
                Text(".*").font(.system(size: 11, weight: .semibold, design: .monospaced))
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .onChange(of: controller.searchIsRegex) { _, _ in controller.updateSearch() }

            Button(action: { controller.previousSearchMatch() }) {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)

            Button(action: { controller.nextSearchMatch() }) {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)

            Button(action: { controller.closeSearch() }) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(scheme.borderSubtle, lineWidth: 1)
        )
        .shadow(radius: 8)
    }

    private var serialStatusBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "cable.connector")
                .foregroundColor(scheme.accentColor)
            if let opts = controller.profile.serialOptions {
                Text("\(opts.portPath)  •  \(opts.baudRate) baud  •  \(opts.dataBits)\(opts.parity.rawValue.prefix(1).uppercased())\(opts.stopBits)")
                    .font(.system(size: 11, design: .monospaced))
            }
            Spacer()
            Button("Send Break") {
                controller.sendData(Data([0x03]))
            }
            .controlSize(.small)
            Button("Reconnect") {
                controller.reconnect()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(scheme.chromeBackground)
    }

    private var sessionEndedBanner: some View {
        HStack(spacing: 10) {
            switch controller.sessionState {
            case .closed(let code):
                Image(systemName: "info.circle.fill")
                    .foregroundColor(.orange)
                Text(code != nil ? "Session closed (exit code \(code!))" : "Session closed")
                    .font(.system(size: 12, weight: .medium))
            case .failed(let msg):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.red)
                Text("Connection failed: \(msg)")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            default:
                EmptyView()
            }
            Spacer()
            Button("Reconnect") {
                controller.reconnect()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button("Close Pane") {
                workspace.closePane(id: controller.id, in: tabState)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(scheme.chromeBackground)
        .overlay(alignment: .top) {
            Divider().background(scheme.borderSubtle)
        }
    }
}
