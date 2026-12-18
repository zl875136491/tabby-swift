import SwiftUI
import AppKit
import TabbyCore
import TabbyTerminal

final class TabbyAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApp.windows {
                self.configureWindow(window)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        ConfigService.shared.config.appearance.lastTabClosesWindow
    }

    private func configureWindow(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isOpaque = false
        window.backgroundColor = .clear
    }
}

@main
struct TabbySwiftApp: App {
    @NSApplicationDelegateAdaptor(TabbyAppDelegate.self) var appDelegate
    @StateObject private var configService = ConfigService.shared
    @StateObject private var workspace = WorkspaceStore.shared
    @StateObject private var l10n = LocalizationService.shared

    var body: some Scene {
        WindowGroup {
            MainWindowView(workspace: workspace, configService: configService)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 760)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(l10n.t("menu.settings")) {
                    workspace.openSettingsTab()
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button(l10n.t("menu.new_tab")) {
                    workspace.openNewTab()
                }
                .keyboardShortcut("t", modifiers: .command)

                Button(l10n.t("sidebar.new_ssh")) {
                    workspace.beginCreateProfile(type: .ssh)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button(l10n.t("menu.profiles")) {
                    workspace.isProfileSelectorOpen.toggle()
                }
                .keyboardShortcut("e", modifiers: .command)

                Button(l10n.t("menu.command_palette")) {
                    workspace.isCommandPaletteOpen.toggle()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Divider()

                Button(l10n.t("menu.close_tab")) {
                    workspace.closeActiveTab()
                }
                .keyboardShortcut("w", modifiers: .command)

                Button(l10n.t("menu.close_pane")) {
                    workspace.closeActivePane()
                }
                .keyboardShortcut("w", modifiers: [.command, .shift])

                Button(l10n.t("menu.reopen_tab")) {
                    workspace.reopenClosedTab()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            }

            CommandMenu(l10n.t("menu.view")) {
                Button(l10n.t("menu.toggle_sidebar")) {
                    workspace.toggleSidebar()
                }
                .keyboardShortcut("b", modifiers: .command)

                Divider()

                Button(l10n.t("menu.zoom_in")) {
                    workspace.zoomIn()
                }
                .keyboardShortcut("=", modifiers: .command)

                Button(l10n.t("menu.zoom_out")) {
                    workspace.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)

                Button(l10n.t("menu.reset_zoom")) {
                    workspace.resetZoom()
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            CommandMenu(l10n.t("menu.terminal")) {
                Button(l10n.t("menu.find")) {
                    workspace.toggleSearchInActivePane()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button(l10n.t("menu.clear")) {
                    workspace.clearActivePane()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button(l10n.t("menu.toggle_sftp")) {
                    workspace.toggleSFTPInActivePane()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            CommandMenu(l10n.t("menu.panes")) {
                Button(l10n.t("menu.split_right")) {
                    workspace.splitActivePane(direction: .right)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button(l10n.t("menu.split_down")) {
                    workspace.splitActivePane(direction: .bottom)
                }
                .keyboardShortcut("d", modifiers: .command)

                Divider()

                Button(l10n.t("menu.focus_left")) {
                    workspace.focusPane(direction: .left)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

                Button(l10n.t("menu.focus_right")) {
                    workspace.focusPane(direction: .right)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])

                Button(l10n.t("menu.focus_up")) {
                    workspace.focusPane(direction: .top)
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])

                Button(l10n.t("menu.focus_down")) {
                    workspace.focusPane(direction: .bottom)
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])

                Divider()

                Button(l10n.t("menu.maximize_pane")) {
                    workspace.toggleMaximizeActivePane()
                }
                .keyboardShortcut(.return, modifiers: [.command, .option])

                Button(l10n.t("menu.equalize_panes")) {
                    workspace.equalizeActiveTabPanes()
                }

                Button(l10n.t("menu.explode_tab")) {
                    workspace.explodeActiveTab()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])

                Button(l10n.t("menu.combine_tabs")) {
                    workspace.combineAllTabs()
                }
                .keyboardShortcut(",", modifiers: [.command, .shift])
            }

            CommandMenu(l10n.t("menu.tabs")) {
                Button(l10n.t("action.rename_tab")) {
                    workspace.beginRenameActiveTab()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button(l10n.t("action.duplicate_tab")) {
                    workspace.duplicateActiveTab()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Divider()

                Button(l10n.t("menu.next_tab")) {
                    workspace.nextTab()
                }
                .keyboardShortcut(.tab, modifiers: .control)

                Button(l10n.t("menu.prev_tab")) {
                    workspace.previousTab()
                }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])

                Button(l10n.t("menu.move_tab_left")) {
                    workspace.moveActiveTab(delta: -1)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])

                Button(l10n.t("menu.move_tab_right")) {
                    workspace.moveActiveTab(delta: 1)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])

                Divider()

                ForEach(1...9, id: \.self) { num in
                    Button("Tab \(num)") {
                        workspace.selectTab(at: num - 1)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(num)")), modifiers: .command)
                }
            }
        }
    }
}
