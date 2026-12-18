import SwiftUI
import TabbyCore
import TabbyTerminal

enum SidebarTab: String, CaseIterable, Identifiable {
    case connections
    case sessions
    case keys

    var id: String { rawValue }
}

@MainActor
private final class SidebarUIState: ObservableObject {
    @Published var activeTab: SidebarTab = .connections
    @Published var searchQuery: String = ""
    @Published var quickConnectText: String = ""
    @Published var broadcastInput: String = ""
    @Published var collapsedGroupIDs: Set<String> = []
    @Published var showingNewGroupAlert = false
    @Published var newGroupName = ""
}

struct SidebarView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject var l10n: LocalizationService = .shared
    @StateObject private var ui = SidebarUIState()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    var body: some View {
        VStack(spacing: 0) {
            // Segmented Switcher: Connections | Active Sessions | SSH Keys
            HStack(spacing: 3) {
                sidebarSegmentButton(.connections, icon: "server.rack", title: l10n.t("sidebar.connections"))
                sidebarSegmentButton(.sessions, icon: "bolt.horizontal.circle", title: l10n.t("sidebar.sessions"), badge: workspace.allActiveSessions().count)
                sidebarSegmentButton(.keys, icon: "key.fill", title: l10n.t("sidebar.keys"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(scheme.chromeBackground)

            Divider().background(scheme.borderSubtle)

            switch ui.activeTab {
            case .connections:
                connectionsTab
            case .sessions:
                activeSessionsTab
            case .keys:
                SSHKeyManagerView(workspace: workspace, scheme: scheme, compact: true)
            }
        }
        .background(scheme.chromeBackground.opacity(configService.config.appearance.vibrancy ? 0.45 : 0.92))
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

    private func sidebarSegmentButton(_ tab: SidebarTab, icon: String, title: String, badge: Int = 0) -> some View {
        let selected = ui.activeTab == tab
        return Button(action: { ui.activeTab = tab }) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(selected ? scheme.accentColor : Color.secondary.opacity(0.3), in: Capsule())
                        .foregroundColor(selected ? .white : .primary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? scheme.tabActiveBackground : Color.clear)
            )
            .foregroundColor(selected ? scheme.foregroundRGB.swiftUIColor : scheme.foregroundRGB.swiftUIColor.opacity(0.65))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 1. Connections Tree (SSH / Groups / ~/.ssh/config / Local / Serial)

    private var connectionsTab: some View {
        VStack(spacing: 0) {
            // Inline Quick Connect Bar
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
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(scheme.backgroundRGB.swiftUIColor.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(scheme.borderSubtle, lineWidth: 1))
            .padding(.horizontal, 8)
            .padding(.top, 8)

            // Search + Quick Create SSH / Group
            HStack(spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    TextField(l10n.t("sidebar.search_placeholder"), text: $ui.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(scheme.backgroundRGB.swiftUIColor.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))

                Button(action: {
                    workspace.beginCreateProfile(type: .ssh)
                }) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(scheme.accentColor)
                }
                .buttonStyle(.plain)
                .help(l10n.t("sidebar.new_ssh"))

                Button(action: { ui.showingNewGroupAlert = true }) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(l10n.t("sidebar.new_group"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)

            Divider().background(scheme.borderSubtle)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    // User Profile Groups
                    ForEach(configService.config.groups) { group in
                        let groupProfiles = filterProfiles(configService.config.profiles.filter { $0.groupID == group.id })
                        groupSection(
                            id: "group:\(group.id)",
                            title: group.name,
                            icon: "folder.fill",
                            count: groupProfiles.count,
                            profiles: groupProfiles,
                            onDeleteGroup: { configService.deleteGroup(id: group.id) }
                        )
                    }

                    // Ungrouped Saved Profiles (SSH / Telnet / Serial / Custom Local)
                    let ungrouped = filterProfiles(configService.config.profiles.filter { $0.groupID == nil })
                    if !ungrouped.isEmpty || configService.config.groups.isEmpty {
                        groupSection(
                            id: "saved",
                            title: configService.config.groups.isEmpty ? l10n.t("sidebar.group.saved") : l10n.t("sidebar.group.ungrouped"),
                            icon: "star.fill",
                            count: ungrouped.count,
                            profiles: ungrouped,
                            emptyCTA: true
                        )
                    }

                    // Imported ~/.ssh/config Hosts
                    if configService.config.ssh.importOpenSSHConfig {
                        let sshConfigHosts = filterProfiles(SSHConfigParser.parseDefaultConfig())
                        if !sshConfigHosts.isEmpty {
                            groupSection(
                                id: "ssh-config",
                                title: l10n.t("sidebar.group.ssh_config"),
                                icon: "network",
                                count: sshConfigHosts.count,
                                profiles: sshConfigHosts
                            )
                        }
                    }

                    // Builtin Local Shells
                    if configService.config.terminal.showBuiltinProfiles {
                        let locals = filterProfiles(Profile.discoverBuiltinLocalProfiles())
                        if !locals.isEmpty {
                            groupSection(
                                id: "local",
                                title: l10n.t("sidebar.group.local"),
                                icon: "terminal",
                                count: locals.count,
                                profiles: locals
                            )
                        }
                    }

                    // Live Serial Ports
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
                        groupSection(
                            id: "serial",
                            title: l10n.t("sidebar.group.serial"),
                            icon: "cable.connector",
                            count: serials.count,
                            profiles: serials
                        )
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
            }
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

    private func groupSection(
        id: String,
        title: String,
        icon: String,
        count: Int,
        profiles: [Profile],
        emptyCTA: Bool = false,
        onDeleteGroup: (() -> Void)? = nil
    ) -> some View {
        let isCollapsed = ui.collapsedGroupIDs.contains(id)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 12)
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundColor(scheme.accentColor.opacity(0.85))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(scheme.foregroundRGB.swiftUIColor.opacity(0.8))
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .onTapGesture {
                if isCollapsed { ui.collapsedGroupIDs.remove(id) }
                else { ui.collapsedGroupIDs.insert(id) }
            }
            .contextMenu {
                Button(l10n.t("sidebar.new_ssh")) {
                    workspace.beginCreateProfile(type: .ssh)
                }
                if let onDeleteGroup {
                    Divider()
                    Button(l10n.t("action.delete"), role: .destructive, action: onDeleteGroup)
                }
            }

            if !isCollapsed {
                if profiles.isEmpty && emptyCTA {
                    Button(action: { workspace.beginCreateProfile(type: .ssh) }) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle")
                            Text(l10n.t("sidebar.add_first_ssh"))
                        }
                        .font(.system(size: 11))
                        .foregroundColor(scheme.accentColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(scheme.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 4)
                } else {
                    ForEach(profiles) { profile in
                        profileRow(profile)
                    }
                }
            }
        }
    }

    private func profileRow(_ profile: Profile) -> some View {
        HStack(spacing: 8) {
            Image(systemName: profile.resolvedSymbol)
                .font(.system(size: 12))
                .foregroundColor(profile.type == .ssh ? .green : scheme.accentColor)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(scheme.foregroundRGB.swiftUIColor)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(scheme.backgroundRGB.swiftUIColor.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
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
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(sessions) { item in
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

                                Button(action: {
                                    item.controller.reconnect()
                                }) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10))
                                }
                                .buttonStyle(.plain)
                                .help(l10n.t("action.reconnect"))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(isCurrent ? scheme.accentColor.opacity(0.18) : scheme.backgroundRGB.swiftUIColor.opacity(0.4))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(isCurrent ? scheme.accentColor.opacity(0.6) : scheme.borderSubtle, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                workspace.focusSession(tabID: item.tabID, paneID: item.paneID)
                            }
                        }
                    }
                    .padding(8)
                }
            }

            Divider().background(scheme.borderSubtle)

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
            .background(scheme.chromeBackground)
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
