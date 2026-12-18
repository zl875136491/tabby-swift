import Foundation
import SwiftUI
import Combine
import TabbyCore
import TabbyTerminal

public struct ToastMessage: Identifiable, Equatable {
    public let id = UUID()
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

@MainActor
public final class SplitTabState: ObservableObject, Identifiable {
    public let id: UUID
    @Published public var root: SplitNode
    @Published public var panes: [UUID: TerminalController]
    @Published public var focusedPaneID: UUID
    @Published public var maximizedPaneID: UUID? = nil
    @Published public var customTitle: String? = nil
    @Published public var colorHex: String? = nil
    @Published public var isPinned: Bool = false

    public init(id: UUID = UUID(), initialController: TerminalController) {
        self.id = id
        self.root = .leaf(paneID: initialController.id)
        self.panes = [initialController.id: initialController]
        self.focusedPaneID = initialController.id
    }

    public var focusedController: TerminalController? {
        panes[focusedPaneID] ?? panes.values.first
    }

    public var displayTitle: String {
        if let custom = customTitle, !custom.isEmpty { return custom }
        return focusedController?.title ?? "Terminal"
    }

    public var displayIcon: String {
        focusedController?.profile.resolvedSymbol ?? "terminal"
    }
}

public enum WorkspaceTabKind: Identifiable {
    case terminal(SplitTabState)
    case settings(UUID)

    public var id: UUID {
        switch self {
        case .terminal(let state): return state.id
        case .settings(let id): return id
        }
    }
}

public struct ActiveSessionItem: Identifiable {
    public var id: UUID { paneID }
    public let tabID: UUID
    public let tabIndex: Int
    public let paneID: UUID
    public let controller: TerminalController
}

public enum SecondaryPageKind: String, Identifiable, Equatable {
    case connections
    case settings

    public var id: String { rawValue }
}

@MainActor
public final class WorkspaceStore: ObservableObject {
    public static let shared = WorkspaceStore()

    @Published public var tabs: [WorkspaceTabKind] = []
    @Published public var activeTabID: UUID? = nil
    @Published public var activeSecondaryPage: SecondaryPageKind? = nil
    @Published public var isCommandPaletteOpen: Bool = false
    @Published public var isProfileSelectorOpen: Bool = false
    @Published public var renamingTabID: UUID? = nil
    @Published public var renameDraft: String = ""
    @Published public var toasts: [ToastMessage] = []
    @Published public var editingProfile: Profile? = nil
    @Published public var isCreatingProfile: Bool = false

    public var isSettingsPresented: Bool {
        get { activeSecondaryPage == .settings }
        set { activeSecondaryPage = newValue ? .settings : nil }
    }

    public var isConnectionsPagePresented: Bool {
        get { activeSecondaryPage == .connections }
        set { activeSecondaryPage = newValue ? .connections : nil }
    }

    private var closedProfilesHistory: [Profile] = []
    private let configService: ConfigService

    public init(configService: ConfigService? = nil) {
        self.configService = configService ?? .shared
        openNewTab()
    }

    public func toggleSidebar() {
        configService.config.appearance.showSidebar.toggle()
    }

    public func beginCreateProfile(type: ProfileType) {
        isCreatingProfile = true
        switch type {
        case .ssh:
            editingProfile = Profile(type: .ssh, name: "New SSH", disableDynamicTitle: true, sshOptions: SSHProfileOptions())
        case .local:
            editingProfile = Profile(type: .local, name: "Local Shell", localOptions: LocalProfileOptions())
        case .telnet:
            editingProfile = Profile(type: .telnet, name: "New Telnet", telnetOptions: TelnetProfileOptions())
        case .serial:
            let firstPort = SerialSession.availablePorts().first ?? "/dev/cu.usbserial"
            editingProfile = Profile(type: .serial, name: "New Serial", serialOptions: SerialProfileOptions(portPath: firstPort))
        }
    }

    public func beginEditProfile(_ profile: Profile) {
        isCreatingProfile = false
        editingProfile = profile
    }

    public func openProfileWithSFTP(_ profile: Profile) {
        openNewTab(profile: profile)
        activeTerminalController?.isSFTPOpen = true
    }

    public func allActiveSessions() -> [ActiveSessionItem] {
        var list: [ActiveSessionItem] = []
        for (idx, tab) in tabs.enumerated() {
            if case .terminal(let state) = tab {
                for paneID in state.root.allPaneIDs {
                    if let ctrl = state.panes[paneID] {
                        list.append(ActiveSessionItem(tabID: state.id, tabIndex: idx, paneID: paneID, controller: ctrl))
                    }
                }
            }
        }
        return list
    }

    public func focusSession(tabID: UUID, paneID: UUID) {
        activeTabID = tabID
        for tab in tabs {
            if case .terminal(let state) = tab, state.id == tabID {
                state.focusedPaneID = paneID
                state.maximizedPaneID = nil
                objectWillChange.send()
                break
            }
        }
    }

    public func broadcastCommand(_ command: String) {
        let payload = Data((command + "\r").utf8)
        let sessions = allActiveSessions()
        var count = 0
        for item in sessions where item.controller.sessionState.isAlive {
            item.controller.sendData(payload)
            count += 1
        }
        showToast("已广播发送到 \(count) 个活跃会话")
    }

    public var activeTab: WorkspaceTabKind? {
        tabs.first(where: { $0.id == activeTabID })
    }

    public var activeSplitTab: SplitTabState? {
        guard case .terminal(let state) = activeTab else { return nil }
        return state
    }

    public var activeTerminalController: TerminalController? {
        activeSplitTab?.focusedController
    }

    // MARK: - Tab Operations

    public func openNewTab(profile: Profile? = nil, sshPassword: String? = nil) {
        let resolvedProfile = profile ?? configService.defaultProfile()
        configService.recordRecentProfile(resolvedProfile)
        if resolvedProfile.type == .ssh {
            PortForwardManager.shared.syncConfiguredForwards(for: resolvedProfile)
        }
        let controller = TerminalController(
            profile: resolvedProfile,
            scrollbackLines: configService.config.terminal.scrollbackLines,
            sshPassword: sshPassword
        )
        let splitState = SplitTabState(initialController: controller)
        tabs.append(.terminal(splitState))
        activeTabID = splitState.id
        activeSecondaryPage = nil
    }

    public func openConnectionsPage() {
        activeSecondaryPage = .connections
    }

    public func openSettingsTab() {
        activeSecondaryPage = .settings
    }

    public func closeSettings() {
        activeSecondaryPage = nil
    }

    public func closeSecondaryPage() {
        activeSecondaryPage = nil
    }

    public func togglePortForwardsInActivePane() {
        guard let ctrl = activeTerminalController, ctrl.profile.type == .ssh else { return }
        ctrl.isPortForwardsOpen.toggle()
    }

    public func closeTab(id: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = tabs.remove(at: idx)
        if case .terminal(let state) = removed {
            if let profile = state.focusedController?.profile {
                closedProfilesHistory.append(profile)
                if closedProfilesHistory.count > 20 {
                    closedProfilesHistory.removeFirst()
                }
            }
            for ctrl in state.panes.values {
                ctrl.close()
            }
        }
        if activeTabID == id {
            if tabs.isEmpty {
                if configService.config.appearance.lastTabClosesWindow {
                    NSApp.keyWindow?.close()
                } else {
                    openNewTab()
                }
            } else {
                let nextIdx = min(idx, tabs.count - 1)
                activeTabID = tabs[nextIdx].id
            }
        }
    }

    public func closeActiveTab() {
        guard let id = activeTabID else { return }
        closeTab(id: id)
    }

    public func reopenClosedTab() {
        guard let last = closedProfilesHistory.popLast() else {
            showToast("No recently closed tabs")
            return
        }
        openNewTab(profile: last)
    }

    public func duplicateActiveTab() {
        guard let profile = activeTerminalController?.profile else { return }
        openNewTab(profile: profile)
    }

    public func selectTab(at index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        activeTabID = tabs[index].id
    }

    public func nextTab() {
        guard tabs.count > 1, let id = activeTabID,
              let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let next = (idx + 1) % tabs.count
        activeTabID = tabs[next].id
    }

    public func previousTab() {
        guard tabs.count > 1, let id = activeTabID,
              let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let prev = (idx - 1 + tabs.count) % tabs.count
        activeTabID = tabs[prev].id
    }

    public func moveActiveTab(delta: Int) {
        guard tabs.count > 1, let id = activeTabID,
              let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let target = max(0, min(tabs.count - 1, idx + delta))
        guard target != idx else { return }
        let item = tabs.remove(at: idx)
        tabs.insert(item, at: target)
    }

    public func beginRenameActiveTab() {
        guard let tab = activeSplitTab else { return }
        renamingTabID = tab.id
        renameDraft = tab.displayTitle
    }

    public func commitRenameTab() {
        guard let id = renamingTabID else { return }
        for tab in tabs {
            if case .terminal(let state) = tab, state.id == id {
                let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                state.customTitle = trimmed.isEmpty ? nil : trimmed
                objectWillChange.send()
            }
        }
        renamingTabID = nil
    }

    // MARK: - Split Pane Operations

    public func splitActivePane(direction: SplitDirection, profile: Profile? = nil) {
        guard let tab = activeSplitTab else { return }
        let targetProfile: Profile
        if let profile {
            targetProfile = profile
        } else if var current = tab.focusedController?.profile {
            // Preserve current working directory for local shells
            if current.type == .local,
               let cwd = tab.focusedController?.currentWorkingDirectory ?? tab.focusedController?.session?.currentWorkingDirectory() {
                var opts = current.localOptions ?? LocalProfileOptions()
                opts.cwd = cwd
                current.localOptions = opts
            }
            targetProfile = current
        } else {
            targetProfile = configService.defaultProfile()
        }

        let newController = TerminalController(
            profile: targetProfile,
            scrollbackLines: configService.config.terminal.scrollbackLines
        )
        tab.panes[newController.id] = newController
        tab.root = tab.root.splitting(paneID: tab.focusedPaneID, direction: direction, newPaneID: newController.id)
        tab.maximizedPaneID = nil
        tab.focusedPaneID = newController.id
        objectWillChange.send()
    }

    public func closeActivePane() {
        guard let tab = activeSplitTab else { return }
        let targetID = tab.focusedPaneID
        closePane(id: targetID, in: tab)
    }

    public func closePane(id paneID: UUID, in tab: SplitTabState) {
        tab.panes[paneID]?.close()
        tab.panes.removeValue(forKey: paneID)
        if tab.maximizedPaneID == paneID {
            tab.maximizedPaneID = nil
        }
        if let newRoot = tab.root.removing(paneID: paneID) {
            tab.root = newRoot
            if tab.focusedPaneID == paneID, let nextID = newRoot.allPaneIDs.first {
                tab.focusedPaneID = nextID
            }
            objectWillChange.send()
        } else {
            closeTab(id: tab.id)
        }
    }

    public func focusPane(direction: SplitDirection) {
        guard let tab = activeSplitTab else { return }
        if let neighbor = tab.root.neighbor(of: tab.focusedPaneID, direction: direction) {
            tab.focusedPaneID = neighbor
            tab.maximizedPaneID = nil
            objectWillChange.send()
        }
    }

    public func toggleMaximizeActivePane() {
        guard let tab = activeSplitTab, tab.root.paneCount > 1 else { return }
        if tab.maximizedPaneID == tab.focusedPaneID {
            tab.maximizedPaneID = nil
        } else {
            tab.maximizedPaneID = tab.focusedPaneID
        }
        objectWillChange.send()
    }

    public func equalizeActiveTabPanes() {
        guard let tab = activeSplitTab else { return }
        tab.root = tab.root.equalized()
        objectWillChange.send()
    }

    /// Explode all panes in current tab into individual tabs (matching Tabby's explode-tab)
    public func explodeActiveTab() {
        guard let tab = activeSplitTab, tab.panes.count > 1 else { return }
        let paneIDs = tab.root.allPaneIDs
        guard let firstID = paneIDs.first, let firstCtrl = tab.panes[firstID] else { return }
        tab.root = .leaf(paneID: firstID)
        tab.focusedPaneID = firstID
        tab.maximizedPaneID = nil
        var remaining: [TerminalController] = []
        for pid in paneIDs.dropFirst() {
            if let ctrl = tab.panes.removeValue(forKey: pid) {
                remaining.append(ctrl)
            }
        }
        tab.panes = [firstID: firstCtrl]
        for ctrl in remaining {
            let newTab = SplitTabState(initialController: ctrl)
            tabs.append(.terminal(newTab))
        }
        objectWillChange.send()
    }

    /// Combine all terminal tabs into split panes in the active tab (matching Tabby's combine-tabs)
    public func combineAllTabs() {
        guard let targetTab = activeSplitTab else { return }
        var toRemove: [UUID] = []
        for tab in tabs {
            if case .terminal(let other) = tab, other.id != targetTab.id {
                for (pid, ctrl) in other.panes {
                    targetTab.panes[pid] = ctrl
                    targetTab.root = targetTab.root.splitting(paneID: targetTab.focusedPaneID, direction: .right, newPaneID: pid)
                }
                toRemove.append(other.id)
            }
        }
        tabs.removeAll { toRemove.contains($0.id) }
        targetTab.root = targetTab.root.equalized()
        objectWillChange.send()
    }

    // MARK: - Quick Connect Parser

    public func quickConnect(_ input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if trimmed.lowercased().hasPrefix("telnet ") {
            let rest = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            let parts = rest.split(separator: ":").map(String.init)
            let host = parts.first ?? rest
            let port = parts.count > 1 ? (Int(parts[1]) ?? 23) : 23
            let profile = Profile(
                type: .telnet,
                name: "Telnet \(host):\(port)",
                telnetOptions: TelnetProfileOptions(host: host, port: port)
            )
            openNewTab(profile: profile)
            return
        }

        if trimmed.hasPrefix("/dev/") {
            let parts = trimmed.split(separator: " ").map(String.init)
            let path = parts[0]
            let baud = parts.count > 1 ? (Int(parts[1]) ?? 115200) : 115200
            let profile = Profile(
                type: .serial,
                name: "Serial \(URL(fileURLWithPath: path).lastPathComponent)",
                serialOptions: SerialProfileOptions(portPath: path, baudRate: baud)
            )
            openNewTab(profile: profile)
            return
        }

        // Default: SSH quick connect ([ssh ]user@host[:port])
        var target = trimmed
        if target.lowercased().hasPrefix("ssh ") {
            target = String(target.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        }
        var user = NSUserName()
        var hostPort = target
        if let atIdx = target.firstIndex(of: "@") {
            user = String(target[..<atIdx])
            hostPort = String(target[target.index(after: atIdx)...])
        }
        let parts = hostPort.split(separator: ":").map(String.init)
        let host = parts.first ?? hostPort
        let port = parts.count > 1 ? (Int(parts[1]) ?? 22) : 22

        let profile = Profile(
            type: .ssh,
            name: "\(user)@\(host)",
            disableDynamicTitle: true,
            sshOptions: SSHProfileOptions(host: host, port: port, user: user)
        )
        openNewTab(profile: profile)
    }

    // MARK: - Font Zoom & Terminal Actions

    public func zoomIn() {
        configService.config.terminal.fontSize = min(36, configService.config.terminal.fontSize + 1)
    }

    public func zoomOut() {
        configService.config.terminal.fontSize = max(9, configService.config.terminal.fontSize - 1)
    }

    public func resetZoom() {
        configService.config.terminal.fontSize = 14
    }

    public func toggleSearchInActivePane() {
        guard let ctrl = activeTerminalController else { return }
        ctrl.isSearchVisible.toggle()
        if !ctrl.isSearchVisible {
            ctrl.closeSearch()
        }
    }

    public func toggleSFTPInActivePane() {
        guard let ctrl = activeTerminalController, ctrl.profile.type == .ssh else { return }
        ctrl.isSFTPOpen.toggle()
    }

    public func clearActivePane() {
        activeTerminalController?.clearBuffer()
    }

    public func showToast(_ message: String, isError: Bool = false) {
        let toast = ToastMessage(text: message, isError: isError)
        toasts.append(toast)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.toasts.removeAll { $0.id == toast.id }
        }
    }
}
