import SwiftUI
import TabbyCore
import TabbyTerminal

@MainActor
private final class SidebarUIState: ObservableObject {
    @Published var hoveredTabID: UUID? = nil
    @Published var showBroadcastBar: Bool = false
    @Published var broadcastInput: String = ""
}

/// Tabby-style native macOS Sidebar:
/// Displays ONLY active connections/sessions, with `+` launching the dedicated Connections Page.
struct SidebarView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject var forwardManager: PortForwardManager = .shared
    @ObservedObject var l10n: LocalizationService = .shared
    @StateObject private var ui = SidebarUIState()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    private var terminalTabs: [SplitTabState] {
        workspace.tabs.compactMap { tab in
            if case .terminal(let state) = tab { return state }
            return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Active Connections List (pure Tabby vertical sidebar)
            List {
                Section {
                    ForEach(terminalTabs) { tabState in
                        activeTabRow(tabState)
                    }

                    // Prominent `+` button right below active connections (Tabby pattern)
                    Button(action: { workspace.openConnectionsPage() }) {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 14))
                                .foregroundColor(.accentColor)
                            Text(l10n.t("action.connect_new_tab"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.primary)
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .help(l10n.t("toolbar.profiles"))
                } header: {
                    HStack {
                        Text(l10n.t("sidebar.sessions"))
                        Spacer()
                        Text("\(terminalTabs.count)")
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                    }
                }
            }
            .listStyle(.sidebar)

            // Optional Multi-Connection Broadcast Input Bar
            if ui.showBroadcastBar {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                        Text(l10n.t("sidebar.broadcast_toggle"))
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Button(action: { ui.showBroadcastBar = false }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.borderless)
                    }
                    HStack(spacing: 5) {
                        TextField(l10n.t("sidebar.broadcast_placeholder"), text: $ui.broadcastInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .onSubmit { sendBroadcast() }
                        Button(l10n.t("sidebar.send_all")) {
                            sendBroadcast()
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(8)
            }

            Divider()

            // Minimal Bottom Action Bar: + (Connections Page) | Broadcast | Settings
            HStack(spacing: 10) {
                Button(action: { workspace.openConnectionsPage() }) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help(l10n.t("sidebar.connections"))

                Button(action: { ui.showBroadcastBar.toggle() }) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 12))
                        .foregroundColor(ui.showBroadcastBar ? .orange : .secondary)
                }
                .buttonStyle(.borderless)
                .help(l10n.t("sidebar.broadcast_toggle"))

                if forwardManager.activeCount > 0 {
                    Button(action: { workspace.openConnectionsPage() }) {
                        HStack(spacing: 3) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text("\(forwardManager.activeCount)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        }
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("forwards.title"))
                }

                Spacer()

                Button(action: { workspace.openSettingsTab() }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .help(l10n.t("toolbar.settings"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func activeTabRow(_ tabState: SplitTabState) -> some View {
        let isActive = (workspace.activeTabID == tabState.id && workspace.activeSecondaryPage == nil)
        let ctrl = tabState.focusedController
        let paneCount = tabState.root.paneCount
        let isHovered = (ui.hoveredTabID == tabState.id)

        return HStack(spacing: 8) {
            Circle()
                .fill(statusColor(for: ctrl?.sessionState ?? .idle))
                .frame(width: 7, height: 7)

            Image(systemName: tabState.displayIcon)
                .font(.system(size: 12))
                .foregroundColor(isActive ? .accentColor : .secondary)
                .frame(width: 15)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(tabState.displayTitle)
                        .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                        .lineLimit(1)
                    if paneCount > 1 {
                        Text("\(paneCount)窗格")
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.18), in: Capsule())
                            .foregroundColor(.secondary)
                    }
                }
                if let sub = ctrl?.currentWorkingDirectory ?? ctrl?.profile.subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if isHovered || isActive {
                Button(action: { workspace.closeTab(id: tabState.id) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 16, height: 16)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isActive ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.activeSecondaryPage = nil
            workspace.activeTabID = tabState.id
        }
        .onHover { hovering in
            ui.hoveredTabID = hovering ? tabState.id : nil
        }
        .contextMenu {
            Button(l10n.t("action.rename_tab")) {
                workspace.activeTabID = tabState.id
                workspace.beginRenameActiveTab()
            }
            Button(l10n.t("action.duplicate_tab")) {
                workspace.activeTabID = tabState.id
                workspace.duplicateActiveTab()
            }
            if ctrl?.profile.type == .ssh {
                Divider()
                Button(l10n.t("action.open_sftp")) {
                    workspace.activeSecondaryPage = nil
                    workspace.activeTabID = tabState.id
                    ctrl?.isSFTPOpen.toggle()
                }
                Button(l10n.t("forwards.title")) {
                    workspace.activeSecondaryPage = nil
                    workspace.activeTabID = tabState.id
                    ctrl?.isPortForwardsOpen.toggle()
                }
            }
            Divider()
            Button(l10n.t("action.reconnect")) {
                ctrl?.reconnect()
            }
            Button(l10n.t("action.close_tab"), role: .destructive) {
                workspace.closeTab(id: tabState.id)
            }
        }
    }

    private func sendBroadcast() {
        let cmd = ui.broadcastInput
        guard !cmd.isEmpty else { return }
        workspace.broadcastCommand(cmd)
        ui.broadcastInput = ""
    }

    private func statusColor(for state: SessionState) -> Color {
        switch state {
        case .running: return .green
        case .connecting: return .yellow
        case .idle: return .gray
        case .closed, .failed: return .red
        }
    }
}
