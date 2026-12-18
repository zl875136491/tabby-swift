import Foundation

public struct HotkeyDescription: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let category: String

    public init(id: String, name: String, category: String) {
        self.id = id
        self.name = name
        self.category = category
    }
}

public enum HotkeyRegistry {
    public static let descriptions: [HotkeyDescription] = [
        HotkeyDescription(id: "new-tab", name: "New Tab", category: "Tabs"),
        HotkeyDescription(id: "close-tab", name: "Close Tab", category: "Tabs"),
        HotkeyDescription(id: "reopen-tab", name: "Reopen Closed Tab", category: "Tabs"),
        HotkeyDescription(id: "rename-tab", name: "Rename Tab", category: "Tabs"),
        HotkeyDescription(id: "duplicate-tab", name: "Duplicate Tab", category: "Tabs"),
        HotkeyDescription(id: "next-tab", name: "Next Tab", category: "Tabs"),
        HotkeyDescription(id: "previous-tab", name: "Previous Tab", category: "Tabs"),
        HotkeyDescription(id: "move-tab-left", name: "Move Tab Left", category: "Tabs"),
        HotkeyDescription(id: "move-tab-right", name: "Move Tab Right", category: "Tabs"),
        HotkeyDescription(id: "split-right", name: "Split Pane Right", category: "Panes"),
        HotkeyDescription(id: "split-bottom", name: "Split Pane Down", category: "Panes"),
        HotkeyDescription(id: "close-pane", name: "Close Active Pane", category: "Panes"),
        HotkeyDescription(id: "pane-nav-left", name: "Focus Left Pane", category: "Panes"),
        HotkeyDescription(id: "pane-nav-right", name: "Focus Right Pane", category: "Panes"),
        HotkeyDescription(id: "pane-nav-up", name: "Focus Up Pane", category: "Panes"),
        HotkeyDescription(id: "pane-nav-down", name: "Focus Down Pane", category: "Panes"),
        HotkeyDescription(id: "pane-maximize", name: "Toggle Maximize Pane", category: "Panes"),
        HotkeyDescription(id: "explode-tab", name: "Explode Panes into Tabs", category: "Panes"),
        HotkeyDescription(id: "combine-tabs", name: "Combine All Tabs into Panes", category: "Panes"),
        HotkeyDescription(id: "profile-selector", name: "Open Profiles & Quick Connect", category: "Navigation"),
        HotkeyDescription(id: "command-selector", name: "Open Command Palette", category: "Navigation"),
        HotkeyDescription(id: "settings", name: "Open Settings", category: "Navigation"),
        HotkeyDescription(id: "search", name: "Search in Terminal", category: "Terminal"),
        HotkeyDescription(id: "clear", name: "Clear Terminal Buffer", category: "Terminal"),
        HotkeyDescription(id: "zoom-in", name: "Increase Font Size", category: "Terminal"),
        HotkeyDescription(id: "zoom-out", name: "Decrease Font Size", category: "Terminal"),
        HotkeyDescription(id: "reset-zoom", name: "Reset Font Size", category: "Terminal"),
        HotkeyDescription(id: "toggle-sftp", name: "Toggle SFTP Browser", category: "SSH")
    ]

    public static let defaultMacOSBindings: [String: [String]] = [
        "new-tab": ["⌘-T"],
        "close-tab": ["⌘-W"],
        "reopen-tab": ["⌘-Shift-T"],
        "rename-tab": ["⌘-R"],
        "duplicate-tab": ["⌘-Shift-K"],
        "next-tab": ["Ctrl-Tab"],
        "previous-tab": ["Ctrl-Shift-Tab"],
        "move-tab-left": ["⌘-Shift-Left"],
        "move-tab-right": ["⌘-Shift-Right"],
        "split-right": ["⌘-Shift-D"],
        "split-bottom": ["⌘-D"],
        "close-pane": ["⌘-Shift-W"],
        "pane-nav-left": ["⌘-⌥-Left"],
        "pane-nav-right": ["⌘-⌥-Right"],
        "pane-nav-up": ["⌘-⌥-Up"],
        "pane-nav-down": ["⌘-⌥-Down"],
        "pane-maximize": ["⌘-⌥-Enter"],
        "explode-tab": ["⌘-Shift-."],
        "combine-tabs": ["⌘-Shift-,"],
        "profile-selector": ["⌘-E"],
        "command-selector": ["⌘-Shift-P"],
        "settings": ["⌘-,"],
        "search": ["⌘-F"],
        "clear": ["⌘-K"],
        "zoom-in": ["⌘-="],
        "zoom-out": ["⌘--"],
        "reset-zoom": ["⌘-0"],
        "toggle-sftp": ["⌘-Shift-S"]
    ]
}
