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
    @ObservedObject private var i18n = LocalizationService.shared

    @StateObject private var ui = CommandPaletteUIState()
    @FocusState private var isFocused: Bool

    private var commands: [PaletteCommand] {
        [
            PaletteCommand(title: i18n.t("menu.new_tab"), subtitle: i18n.t("sidebar.group.local"), shortcut: "⌘T", icon: "plus.square") {
                workspace.openNewTab()
            },
            PaletteCommand(title: i18n.t("sidebar.new_ssh"), subtitle: i18n.t("sidebar.connections"), shortcut: "⌘⇧N", icon: "server.rack") {
                workspace.beginCreateProfile(type: .ssh)
            },
            PaletteCommand(title: i18n.t("menu.toggle_sidebar"), subtitle: i18n.t("sidebar.connections"), shortcut: "⌘B", icon: "sidebar.left") {
                workspace.toggleSidebar()
            },
            PaletteCommand(title: i18n.t("menu.profiles"), subtitle: i18n.t("selector.quick_connect_sub"), shortcut: "⌘E", icon: "rectangle.stack.person.crop") {
                workspace.isProfileSelectorOpen = true
            },
            PaletteCommand(title: i18n.t("menu.split_right"), subtitle: i18n.t("menu.panes"), shortcut: "⌘⇧D", icon: "rectangle.split.2x1") {
                workspace.splitActivePane(direction: .right)
            },
            PaletteCommand(title: i18n.t("menu.split_down"), subtitle: i18n.t("menu.panes"), shortcut: "⌘D", icon: "rectangle.split.1x2") {
                workspace.splitActivePane(direction: .bottom)
            },
            PaletteCommand(title: i18n.t("menu.close_pane"), subtitle: i18n.t("menu.panes"), shortcut: "⌘⇧W", icon: "xmark.rectangle") {
                workspace.closeActivePane()
            },
            PaletteCommand(title: i18n.t("menu.maximize_pane"), subtitle: i18n.t("menu.panes"), shortcut: "⌘⌥⏎", icon: "arrow.up.left.and.arrow.down.right") {
                workspace.toggleMaximizeActivePane()
            },
            PaletteCommand(title: i18n.t("menu.equalize_panes"), subtitle: i18n.t("menu.panes"), shortcut: "", icon: "square.grid.2x2") {
                workspace.equalizeActiveTabPanes()
            },
            PaletteCommand(title: i18n.t("menu.explode_tab"), subtitle: i18n.t("menu.tabs"), shortcut: "⌘⇧.", icon: "arrow.up.forward.app") {
                workspace.explodeActiveTab()
            },
            PaletteCommand(title: i18n.t("menu.combine_tabs"), subtitle: i18n.t("menu.tabs"), shortcut: "⌘⇧,", icon: "rectangle.on.rectangle") {
                workspace.combineAllTabs()
            },
            PaletteCommand(title: i18n.t("menu.find"), subtitle: i18n.t("menu.terminal"), shortcut: "⌘F", icon: "magnifyingglass") {
                workspace.toggleSearchInActivePane()
            },
            PaletteCommand(title: i18n.t("menu.clear"), subtitle: i18n.t("menu.terminal"), shortcut: "⌘K", icon: "trash") {
                workspace.clearActivePane()
            },
            PaletteCommand(title: i18n.t("menu.toggle_sftp"), subtitle: "SFTP", shortcut: "⌘⇧S", icon: "folder.badge.gearshape") {
                workspace.toggleSFTPInActivePane()
            },
            PaletteCommand(title: i18n.t("action.rename_tab"), subtitle: i18n.t("menu.tabs"), shortcut: "⌘R", icon: "pencil") {
                workspace.beginRenameActiveTab()
            },
            PaletteCommand(title: i18n.t("menu.reopen_tab"), subtitle: i18n.t("menu.tabs"), shortcut: "⌘⇧T", icon: "arrow.uturn.backward") {
                workspace.reopenClosedTab()
            },
            PaletteCommand(title: i18n.t("action.duplicate_tab"), subtitle: i18n.t("menu.tabs"), shortcut: "⌘⇧K", icon: "plus.square.on.square") {
                workspace.duplicateActiveTab()
            },
            PaletteCommand(title: i18n.t("menu.zoom_in"), subtitle: i18n.t("menu.view"), shortcut: "⌘+", icon: "plus.magnifyingglass") {
                workspace.zoomIn()
            },
            PaletteCommand(title: i18n.t("menu.zoom_out"), subtitle: i18n.t("menu.view"), shortcut: "⌘-", icon: "minus.magnifyingglass") {
                workspace.zoomOut()
            },
            PaletteCommand(title: i18n.t("menu.reset_zoom"), subtitle: i18n.t("menu.view"), shortcut: "⌘0", icon: "1.magnifyingglass") {
                workspace.resetZoom()
            },
            PaletteCommand(title: i18n.t("menu.settings"), subtitle: i18n.t("tab.settings"), shortcut: "⌘,", icon: "gearshape") {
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
                    TextField(i18n.t("palette.placeholder"), text: $ui.query)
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
