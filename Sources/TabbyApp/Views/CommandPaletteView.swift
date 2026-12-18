import SwiftUI
import TabbyCore

private struct PaletteCommand: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let shortcut: String
    let icon: String
    let action: () -> Void
}

@MainActor
private final class CommandPaletteUIState: ObservableObject {
    @Published var query: String = ""
    @Published var selectedIndex: Int = 0
}

struct CommandPaletteView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService

    @StateObject private var ui = CommandPaletteUIState()
    @FocusState private var isFocused: Bool

    private var commands: [PaletteCommand] {
        [
            PaletteCommand(title: "New Tab", subtitle: "Open default shell profile", shortcut: "⌘T", icon: "plus.square") {
                workspace.openNewTab()
            },
            PaletteCommand(title: "Open Profiles & Quick Connect", subtitle: "Launch SSH, Telnet, Serial, or Local Shell", shortcut: "⌘E", icon: "rectangle.stack.person.crop") {
                workspace.isProfileSelectorOpen = true
            },
            PaletteCommand(title: "Split Pane Right", subtitle: "Split current terminal horizontally", shortcut: "⌘⇧D", icon: "rectangle.split.2x1") {
                workspace.splitActivePane(direction: .right)
            },
            PaletteCommand(title: "Split Pane Down", subtitle: "Split current terminal vertically", shortcut: "⌘D", icon: "rectangle.split.1x2") {
                workspace.splitActivePane(direction: .bottom)
            },
            PaletteCommand(title: "Close Active Pane", subtitle: "Close focused terminal pane", shortcut: "⌘⇧W", icon: "xmark.rectangle") {
                workspace.closeActivePane()
            },
            PaletteCommand(title: "Toggle Maximize Pane", subtitle: "Expand or restore focused pane", shortcut: "⌘⌥⏎", icon: "arrow.up.left.and.arrow.down.right") {
                workspace.toggleMaximizeActivePane()
            },
            PaletteCommand(title: "Equalize Panes", subtitle: "Reset split ratios to 50/50", shortcut: "", icon: "square.grid.2x2") {
                workspace.equalizeActiveTabPanes()
            },
            PaletteCommand(title: "Explode Tab Panes into Tabs", subtitle: "Turn each split pane into its own tab", shortcut: "⌘⇧.", icon: "arrow.up.forward.app") {
                workspace.explodeActiveTab()
            },
            PaletteCommand(title: "Combine All Tabs into Panes", subtitle: "Merge all terminal tabs into one split layout", shortcut: "⌘⇧,", icon: "rectangle.on.rectangle") {
                workspace.combineAllTabs()
            },
            PaletteCommand(title: "Find in Terminal", subtitle: "Search scrollback with text or regex", shortcut: "⌘F", icon: "magnifyingglass") {
                workspace.toggleSearchInActivePane()
            },
            PaletteCommand(title: "Clear Terminal Buffer", subtitle: "Erase screen and scrollback history", shortcut: "⌘K", icon: "trash") {
                workspace.clearActivePane()
            },
            PaletteCommand(title: "Toggle SFTP Browser", subtitle: "Open remote file browser for active SSH pane", shortcut: "⌘⇧S", icon: "folder.badge.gearshape") {
                workspace.toggleSFTPInActivePane()
            },
            PaletteCommand(title: "Rename Active Tab", subtitle: "Set custom tab title", shortcut: "⌘R", icon: "pencil") {
                workspace.beginRenameActiveTab()
            },
            PaletteCommand(title: "Reopen Closed Tab", subtitle: "Restore last closed session", shortcut: "⌘⇧T", icon: "arrow.uturn.backward") {
                workspace.reopenClosedTab()
            },
            PaletteCommand(title: "Duplicate Tab", subtitle: "Open another session with the same profile", shortcut: "⌘⇧K", icon: "plus.square.on.square") {
                workspace.duplicateActiveTab()
            },
            PaletteCommand(title: "Increase Font Size", subtitle: "Zoom terminal text in", shortcut: "⌘+", icon: "plus.magnifyingglass") {
                workspace.zoomIn()
            },
            PaletteCommand(title: "Decrease Font Size", subtitle: "Zoom terminal text out", shortcut: "⌘-", icon: "minus.magnifyingglass") {
                workspace.zoomOut()
            },
            PaletteCommand(title: "Reset Font Size", subtitle: "Restore 14pt default font size", shortcut: "⌘0", icon: "1.magnifyingglass") {
                workspace.resetZoom()
            },
            PaletteCommand(title: "Open Settings", subtitle: "Configure appearance, schemes, profiles, and vault", shortcut: "⌘,", icon: "gearshape") {
                workspace.openSettingsTab()
            }
        ]
    }

    private var filteredCommands: [PaletteCommand] {
        let q = ui.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return commands }
        return commands.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { workspace.isCommandPaletteOpen = false }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "command")
                        .foregroundColor(.secondary)
                    TextField("Type a command...", text: $ui.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($isFocused)
                        .onSubmit { executeSelected() }
                    Button(action: { workspace.isCommandPaletteOpen = false }) {
                        Text("ESC")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)

                Divider()

                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filteredCommands.enumerated()), id: \.element.id) { idx, cmd in
                            HStack(spacing: 10) {
                                Image(systemName: cmd.icon)
                                    .frame(width: 20)
                                    .foregroundColor(configService.activeColorScheme.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cmd.title)
                                        .font(.system(size: 13, weight: .medium))
                                    Text(cmd.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if !cmd.shortcut.isEmpty {
                                    Text(cmd.shortcut)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(idx == ui.selectedIndex ? configService.activeColorScheme.accentColor.opacity(0.18) : Color.clear)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                workspace.isCommandPaletteOpen = false
                                cmd.action()
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 360)
            }
            .frame(width: 540)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(configService.activeColorScheme.borderSubtle, lineWidth: 1)
            )
            .shadow(radius: 24)
            .padding(.top, 64)
        }
        .onAppear { isFocused = true }
        .onExitCommand { workspace.isCommandPaletteOpen = false }
    }

    private func executeSelected() {
        let items = filteredCommands
        guard !items.isEmpty else { return }
        let idx = min(ui.selectedIndex, items.count - 1)
        workspace.isCommandPaletteOpen = false
        items[idx].action()
    }
}
