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

    var body: some Scene {
        WindowGroup {
            MainWindowView(workspace: workspace, configService: configService)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    workspace.openSettingsTab()
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button("New Tab") {
                    workspace.openNewTab()
                }
                .keyboardShortcut("t", modifiers: .command)

                Button("Profiles & Quick Connect...") {
                    workspace.isProfileSelectorOpen.toggle()
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("Command Palette...") {
                    workspace.isCommandPaletteOpen.toggle()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Divider()

                Button("Close Tab") {
                    workspace.closeActiveTab()
                }
                .keyboardShortcut("w", modifiers: .command)

                Button("Close Active Pane") {
                    workspace.closeActivePane()
                }
                .keyboardShortcut("w", modifiers: [.command, .shift])

                Button("Reopen Closed Tab") {
                    workspace.reopenClosedTab()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            }

            CommandMenu("Terminal") {
                Button("Find in Terminal...") {
                    workspace.toggleSearchInActivePane()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Clear Buffer") {
                    workspace.clearActivePane()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Toggle SFTP Browser") {
                    workspace.toggleSFTPInActivePane()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Divider()

                Button("Increase Font Size") {
                    workspace.zoomIn()
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("Decrease Font Size") {
                    workspace.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Font Size") {
                    workspace.resetZoom()
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            CommandMenu("Panes") {
                Button("Split Right") {
                    workspace.splitActivePane(direction: .right)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Split Down") {
                    workspace.splitActivePane(direction: .bottom)
                }
                .keyboardShortcut("d", modifiers: .command)

                Divider()

                Button("Focus Left Pane") {
                    workspace.focusPane(direction: .left)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

                Button("Focus Right Pane") {
                    workspace.focusPane(direction: .right)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])

                Button("Focus Up Pane") {
                    workspace.focusPane(direction: .top)
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])

                Button("Focus Down Pane") {
                    workspace.focusPane(direction: .bottom)
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])

                Divider()

                Button("Toggle Maximize Pane") {
                    workspace.toggleMaximizeActivePane()
                }
                .keyboardShortcut(.return, modifiers: [.command, .option])

                Button("Equalize Panes") {
                    workspace.equalizeActiveTabPanes()
                }

                Button("Explode Tab into Tabs") {
                    workspace.explodeActiveTab()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])

                Button("Combine All Tabs into Panes") {
                    workspace.combineAllTabs()
                }
                .keyboardShortcut(",", modifiers: [.command, .shift])
            }

            CommandMenu("Tabs") {
                Button("Rename Active Tab...") {
                    workspace.beginRenameActiveTab()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Duplicate Active Tab") {
                    workspace.duplicateActiveTab()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Divider()

                Button("Next Tab") {
                    workspace.nextTab()
                }
                .keyboardShortcut(.tab, modifiers: .control)

                Button("Previous Tab") {
                    workspace.previousTab()
                }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])

                Button("Move Tab Left") {
                    workspace.moveActiveTab(delta: -1)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])

                Button("Move Tab Right") {
                    workspace.moveActiveTab(delta: 1)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])

                Divider()

                ForEach(1...9, id: \.self) { num in
                    Button("Select Tab \(num)") {
                        workspace.selectTab(at: num - 1)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(num)")), modifiers: .command)
                }
            }
        }
    }
}
