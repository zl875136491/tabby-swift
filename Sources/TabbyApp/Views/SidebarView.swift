import SwiftUI
import TabbyCore
import TabbyTerminal

enum SidebarTab: String, CaseIterable, Identifiable {
    case connections
    case sessions
    case forwards
    case keys

    var id: String { rawValue }
}

@MainActor
private final class SidebarUIState: ObservableObject {
    @Published var activeTab: SidebarTab = .connections
    @Published var searchQuery: String = ""
    @Published var quickConnectText: String = ""
    @Published var broadcastInput: String = ""
    @Published var showingNewGroupAlert = false
    @Published var newGroupName = ""
}

/// Standard macOS native Sidebar using `List` with `.listStyle(.sidebar)`
struct SidebarView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject var forwardManager: PortForwardManager = .shared
    @ObservedObject var l10n: LocalizationService = .shared
    @StateObject private var ui = SidebarUIState()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    var body: some View {
        VStack(spacing: 0) {
            // Native macOS segmented switcher
            Picker("", selection: $ui.activeTab) {
                Image(systemName: "server.rack")
                    .help(l10n.t("sidebar.connections"))
                    .tag(SidebarTab.connections)
                Image(systemName: "bolt.horizontal.circle")
                    .help(l10n.t("sidebar.sessions"))
                    .tag(SidebarTab.sessions)
                Image(systemName: "arrow.left.arrow.right.circle")
                    .help(l10n.t("sidebar.forwards"))
                    .tag(SidebarTab.forwards)
                Image(systemName: "key.fill")
                    .help(l10n.t("sidebar.keys"))
                    .tag(SidebarTab.keys)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)

            // Current tab caption + status badge
            HStack(spacing: 6) {
                Text(currentTabTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if ui.activeTab == .connections {
                    Button(action: { workspace.beginCreateProfile(type: .ssh) }) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("sidebar.new_ssh"))

                    Button(action: { ui.showingNewGroupAlert = true }) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("sidebar.new_group"))
                } else if ui.activeTab == .sessions {
                    Text("\(workspace.allActiveSessions().count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.2), in: Capsule())
                } else if ui.activeTab == .forwards && forwardManager.activeCount > 0 {
                    Text("\(forwardManager.activeCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.2), in: Capsule())
                        .foregroundColor(.green)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            Divider()

            switch ui.activeTab {
            case .connections:
                connectionsTab
            case .sessions:
                activeSessionsTab
            case .forwards:
                PortForwardManagerView(
                    workspace: workspace,
                    configService: configService,
                    scheme: scheme,
                    compact: true
                )
            case .keys:
                SSHKeyManagerView(workspace: workspace, scheme: scheme, compact: true)
            }
        }
        .alert(l10n.t("group.new_title"), isPresented: $ui.showingNewGroupAlert) {
            TextField(l10n.t("group.name_placeholder"), text: $ui.newGroupName)
            Button(l10n.t("action.cancel"), role: .cancel) { ui.newGroupName = "" }
            Button(l10n.t("action.create")) {
                let trimmed = ui.newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    configService.saveGroup(ProfileGroup(name: trimmed))
                }
                ui.newGroupName = ""
            }
        }
    }

    private var currentTabTitle: String {
        switch ui.activeTab {
        case .connections: return l10n.t("sidebar.connections")
        case .sessions: return l10n.t("sidebar.sessions")
        case .forwards: return l10n.t("sidebar.forwards")
        case .keys: return l10n.t("sidebar.keys")
        }
    }

    // MARK: - 1. Connections Sidebar (Native macOS Sidebar List)

    private var connectionsTab: some View {
        VStack(spacing: 0) {
            // Quick Connect + Filter header
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.green)
                    TextField(l10n.t("sidebar.quick_connect"), text: $ui.quickConnectText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .onSubmit {
                            let target = ui.quickConnectText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !target.isEmpty else { return }
                            workspace.quickConnect(target)
                            ui.quickConnectText = ""
                        }
                    if !ui.quickConnectText.isEmpty {
                        Button(action: {
                            workspace.quickConnect(ui.quickConnectText)
                            ui.quickConnectText = ""
                        }) {
                            Image(systemName: "arrow.right.circle.fill")
                                .foregroundColor(.green)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    TextField(l10n.t("sidebar.search_placeholder"), text: $ui.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                    if !ui.searchQuery.isEmpty {
                        Button(action: { ui.searchQuery = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(8)

            Divider()

            // Standard macOS Sidebar List
            List {
                // User Custom Groups
                ForEach(configService.config.groups) { group in
                    let groupProfiles = filterProfiles(configService.config.profiles.filter { $0.groupID == group.id })
                    Section {
                        ForEach(groupProfiles) { profile in
                            sidebarProfileRow(profile)
                        }
                    } header: {
                        HStack {
                            Label(group.name, systemImage: "folder.fill")
                            Spacer()
                            Text("\(groupProfiles.count)")
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                        }
                        .contextMenu {
                            Button(l10n.t("sidebar.new_ssh")) { workspace.beginCreateProfile(type: .ssh) }
                            Divider()
                            Button(l10n.t("action.delete"), role: .destructive) {
                                configService.deleteGroup(id: group.id)
                            }
                        }
                    }
                }

                // Saved / Ungrouped Connections
                let ungrouped = filterProfiles(configService.config.profiles.filter { $0.groupID == nil })
                Section {
                    if ungrouped.isEmpty && configService.config.groups.isEmpty {
                        Button(action: { workspace.beginCreateProfile(type: .ssh) }) {
                            Label(l10n.t("sidebar.add_first_ssh"), systemImage: "plus.circle")
                                .foregroundColor(.accentColor)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(ungrouped) { profile in
                            sidebarProfileRow(profile)
                        }
                    }
                } header: {
                    Text(configService.config.groups.isEmpty ? l10n.t("sidebar.group.saved") : l10n.t("sidebar.group.ungrouped"))
                }

                // Imported ~/.ssh/config Hosts
                if configService.config.ssh.importOpenSSHConfig {
                    let sshConfigHosts = filterProfiles(SSHConfigParser.parseDefaultConfig())
                    if !sshConfigHosts.isEmpty {
                        Section(l10n.t("sidebar.group.ssh_config")) {
                            ForEach(sshConfigHosts) { profile in
                                sidebarProfileRow(profile)
                            }
                        }
                    }
                }

                // Builtin Local Shells
                if configService.config.terminal.showBuiltinProfiles {
                    let locals = filterProfiles(Profile.discoverBuiltinLocalProfiles())
                    if !locals.isEmpty {
                        Section(l10n.t("sidebar.group.local")) {
                            ForEach(locals) { profile in
                                sidebarProfileRow(profile)
                            }
                        }
                    }
                }

                // Serial Devices
                let serials = filterProfiles(SerialSession.availablePorts().map { port in
                    Profile(
                        id: "builtin:serial:\(port)",
                        type: .serial,
                        name: URL(fileURLWithPath: port).lastPathComponent,
                        icon: "cable.connector",
                        isBuiltin: true,
                        serialOptions: SerialProfileOptions(portPath: port, baudRate: 115200)
                    )
                })
                if !serials.isEmpty {
                    Section(l10n.t("sidebar.group.serial")) {
                        ForEach(serials) { profile in
                            sidebarProfileRow(profile)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func filterProfiles(_ list: [Profile]) -> [Profile] {
        let q = ui.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return list }
        return list.filter {
            $0.name.localizedCaseInsensitiveContains(q) ||
            $0.subtitle.localizedCaseInsensitiveContains(q) ||
            $0.type.displayName.localizedCaseInsensitiveContains(q)
        }
    }

    private func sidebarProfileRow(_ profile: Profile) -> some View {
        HStack(spacing: 8) {
            Image(systemName: profile.resolvedSymbol)
                .font(.system(size: 12))
                .foregroundColor(profile.type == .ssh ? .green : .accentColor)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(profile.subtitle)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if profile.type == .ssh {
                Button(action: { workspace.openProfileWithSFTP(profile) }) {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(l10n.t("action.open_sftp"))
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.openNewTab(profile: profile)
        }
        .contextMenu {
            Button(l10n.t("action.connect_new_tab")) {
                workspace.openNewTab(profile: profile)
            }
            Button(l10n.t("action.split_right")) {
                workspace.splitActivePane(direction: .right, profile: profile)
            }
            Button(l10n.t("action.split_down")) {
                workspace.splitActivePane(direction: .bottom, profile: profile)
            }
            if profile.type == .ssh {
                Button(l10n.t("action.open_sftp")) {
                    workspace.openProfileWithSFTP(profile)
                }
            }
            if !profile.isBuiltin {
                Divider()
                Button(l10n.t("action.edit")) {
                    workspace.beginEditProfile(profile)
                }
                Button(l10n.t("action.duplicate")) {
                    _ = configService.duplicateProfile(profile)
                }
                Button(l10n.t("action.delete"), role: .destructive) {
                    configService.deleteProfile(id: profile.id)
                }
            }
        }
    }

    // MARK: - 2. Active Sessions Switcher & Multi-Connection Broadcast

    private var activeSessionsTab: some View {
        let sessions = workspace.allActiveSessions()
        return VStack(spacing: 0) {
            if sessions.isEmpty {
                Spacer()
                Text(l10n.t("sidebar.no_active_sessions"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
            } else {
                List(sessions) { item in
                    let isCurrent = (workspace.activeTabID == item.tabID && workspace.activeSplitTab?.focusedPaneID == item.paneID)
                    HStack(spacing: 8) {
                        Circle()
                            .fill(statusColor(for: item.controller.sessionState))
                            .frame(width: 7, height: 7)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(item.controller.title)
                                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                                    .lineLimit(1)
                                Text(item.controller.profile.type.displayName)
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.2), in: RoundedRectangle(cornerRadius: 3))
                            }
                            Text(item.controller.currentWorkingDirectory ?? item.controller.profile.subtitle)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 4)

                        if item.controller.profile.type == .ssh {
                            Button(action: {
                                workspace.focusSession(tabID: item.tabID, paneID: item.paneID)
                                item.controller.isSFTPOpen.toggle()
                            }) {
                                Image(systemName: "folder.badge.gearshape")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            .help(l10n.t("action.open_sftp"))
                        }

                        Button(action: { item.controller.reconnect() }) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .help(l10n.t("action.reconnect"))
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        workspace.isSettingsPresented = false
                        workspace.focusSession(tabID: item.tabID, paneID: item.paneID)
                    }
                }
                .listStyle(.sidebar)
            }

            Divider()

            // Multi-Connection Broadcast Command Bar
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                    Text(l10n.t("sidebar.broadcast_toggle"))
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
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
