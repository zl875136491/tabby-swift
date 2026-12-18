import SwiftUI
import TabbyCore
import TabbyTerminal

enum ConnectionsSubTab: String, CaseIterable, Identifiable {
    case profiles
    case forwards
    case keys

    var id: String { rawValue }
}

@MainActor
private final class ConnectionsPageUIState: ObservableObject {
    @Published var subTab: ConnectionsSubTab = .profiles
    @Published var searchQuery: String = ""
    @Published var quickConnectText: String = ""
    @Published var selectedGroupFilter: String = "__all__"
    @Published var showingNewGroupAlert = false
    @Published var newGroupName = ""
}

/// Dedicated Secondary Page for creating new connections & managing all connection data
/// (Saved SSH/Telnet/Serial/Local profiles, Groups, ~/.ssh/config, Port Forwards, and SSH Keys).
struct ConnectionsPageView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject var forwardManager: PortForwardManager = .shared
    @ObservedObject var l10n: LocalizationService = .shared
    @StateObject private var ui = ConnectionsPageUIState()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    var body: some View {
        VStack(spacing: 0) {
            // Popup Sheet Header Bar
            HStack(spacing: 12) {
                Image(systemName: "server.rack")
                    .foregroundColor(scheme.accentColor)
                Text(l10n.t("sidebar.connections"))
                    .font(.system(size: 15, weight: .semibold))

                Spacer()

                Picker("", selection: $ui.subTab) {
                    Label(l10n.t("sidebar.connections"), systemImage: "server.rack")
                        .tag(ConnectionsSubTab.profiles)
                    Label(
                        forwardManager.activeCount > 0
                            ? "\(l10n.t("sidebar.forwards")) (\(forwardManager.activeCount))"
                            : l10n.t("sidebar.forwards"),
                        systemImage: "arrow.left.arrow.right.circle"
                    )
                    .tag(ConnectionsSubTab.forwards)
                    Label(l10n.t("sidebar.keys"), systemImage: "key.fill")
                        .tag(ConnectionsSubTab.keys)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 380)

                Spacer()

                Button(action: { workspace.closeSecondaryPage() }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .help(l10n.t("action.close"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(scheme.chromeBackground)

            Divider().background(scheme.borderSubtle)

            switch ui.subTab {
            case .profiles:
                profilesManagerBody
            case .forwards:
                ScrollView {
                    PortForwardManagerView(
                        workspace: workspace,
                        configService: configService,
                        scheme: scheme,
                        compact: false
                    )
                    .padding(24)
                    .frame(maxWidth: 920, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .keys:
                ScrollView {
                    SSHKeyManagerView(workspace: workspace, scheme: scheme, compact: false)
                        .padding(24)
                        .frame(maxWidth: 920, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(scheme.backgroundRGB.swiftUIColor)
        .frame(minWidth: 880, idealWidth: 980, minHeight: 580, idealHeight: 660)
        .sheet(item: $workspace.editingProfile) { profile in
            ProfileEditorSheet(profile: profile, isNew: workspace.isCreatingProfile) { saved in
                configService.saveProfile(saved)
                workspace.showToast("\(l10n.t("action.save")): \(saved.name)")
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

    // MARK: - Profiles & Connections Directory

    private var profilesManagerBody: some View {
        HStack(spacing: 0) {
            // Left Group Filter List inside Connections Page
            List(selection: $ui.selectedGroupFilter) {
                Section(l10n.t("sidebar.connections")) {
                    Label(l10n.t("sidebar.group.saved"), systemImage: "square.grid.2x2")
                        .tag("__all__")
                    Label(l10n.t("sidebar.group.ssh_config"), systemImage: "network")
                        .tag("__ssh_config__")
                    Label(l10n.t("sidebar.group.local"), systemImage: "terminal")
                        .tag("__local__")
                    Label(l10n.t("sidebar.group.serial"), systemImage: "cable.connector")
                        .tag("__serial__")
                }

                if !configService.config.groups.isEmpty {
                    Section(l10n.t("settings.groups")) {
                        ForEach(configService.config.groups) { grp in
                            Label(grp.name, systemImage: "folder.fill")
                                .tag(grp.id)
                                .contextMenu {
                                    Button(l10n.t("action.delete"), role: .destructive) {
                                        if ui.selectedGroupFilter == grp.id {
                                            ui.selectedGroupFilter = "__all__"
                                        }
                                        configService.deleteGroup(id: grp.id)
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(width: 215)

            Divider().background(scheme.borderSubtle)

            // Main Connections Grid/List + Quick Connect Bar
            VStack(spacing: 0) {
                // Action & Quick Connect Bar
                HStack(spacing: 10) {
                    // Quick Connect
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .foregroundColor(.green)
                            .font(.system(size: 12))
                        TextField(l10n.t("sidebar.quick_connect"), text: $ui.quickConnectText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit { triggerQuickConnect() }
                        if !ui.quickConnectText.isEmpty {
                            Button(action: triggerQuickConnect) {
                                Image(systemName: "arrow.right.circle.fill")
                                    .foregroundColor(.green)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                    .frame(maxWidth: 300)

                    // Search Filter
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                            .font(.system(size: 12))
                        TextField(l10n.t("sidebar.search_placeholder"), text: $ui.searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !ui.searchQuery.isEmpty {
                            Button(action: { ui.searchQuery = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))

                    Spacer()

                    Button(action: { workspace.openNewTab() }) {
                        Label(l10n.t("sidebar.group.local"), systemImage: "terminal")
                    }
                    .controlSize(.regular)

                    Button(action: { ui.showingNewGroupAlert = true }) {
                        Label(l10n.t("sidebar.new_group"), systemImage: "folder.badge.plus")
                    }
                    .controlSize(.regular)

                    Menu {
                        Button("SSH") { workspace.beginCreateProfile(type: .ssh) }
                        Button("Local Shell") { workspace.beginCreateProfile(type: .local) }
                        Button("Telnet") { workspace.beginCreateProfile(type: .telnet) }
                        Button("Serial") { workspace.beginCreateProfile(type: .serial) }
                    } label: {
                        Label(l10n.t("sidebar.new_ssh"), systemImage: "plus")
                    } primaryAction: {
                        workspace.beginCreateProfile(type: .ssh)
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(scheme.chromeBackground.opacity(0.5))

                Divider().background(scheme.borderSubtle)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        let sections = visibleSections
                        if sections.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "server.rack")
                                    .font(.system(size: 38))
                                    .foregroundColor(.secondary)
                                Text(l10n.t("sidebar.no_connections"))
                                    .foregroundColor(.secondary)
                                Button(action: { workspace.beginCreateProfile(type: .ssh) }) {
                                    Label(l10n.t("sidebar.add_first_ssh"), systemImage: "plus")
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                        } else {
                            ForEach(sections, id: \.title) { section in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 6) {
                                        Image(systemName: section.icon)
                                            .font(.system(size: 12))
                                            .foregroundColor(scheme.accentColor)
                                        Text(section.title)
                                            .font(.system(size: 13, weight: .semibold))
                                        Text("\(section.profiles.count)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.secondary)
                                        Spacer()
                                    }

                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                                        ForEach(section.profiles) { profile in
                                            connectionCard(profile)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
    }

    private struct ProfileSectionData {
        let title: String
        let icon: String
        let profiles: [Profile]
    }

    private var visibleSections: [ProfileSectionData] {
        var result: [ProfileSectionData] = []
        let filter = ui.selectedGroupFilter

        if filter == "__all__" {
            for grp in configService.config.groups {
                let items = filterProfiles(configService.config.profiles.filter { $0.groupID == grp.id })
                if !items.isEmpty {
                    result.append(ProfileSectionData(title: grp.name, icon: "folder.fill", profiles: items))
                }
            }
            let ungrouped = filterProfiles(configService.config.profiles.filter { $0.groupID == nil })
            if !ungrouped.isEmpty {
                result.append(ProfileSectionData(
                    title: configService.config.groups.isEmpty ? l10n.t("sidebar.group.saved") : l10n.t("sidebar.group.ungrouped"),
                    icon: "star.fill",
                    profiles: ungrouped
                ))
            }
            if configService.config.ssh.importOpenSSHConfig {
                let sshCfg = filterProfiles(SSHConfigParser.parseDefaultConfig())
                if !sshCfg.isEmpty {
                    result.append(ProfileSectionData(title: l10n.t("sidebar.group.ssh_config"), icon: "network", profiles: sshCfg))
                }
            }
            if configService.config.terminal.showBuiltinProfiles {
                let locals = filterProfiles(Profile.discoverBuiltinLocalProfiles())
                if !locals.isEmpty {
                    result.append(ProfileSectionData(title: l10n.t("sidebar.group.local"), icon: "terminal", profiles: locals))
                }
            }
            let serials = filterProfiles(discoverSerialProfiles())
            if !serials.isEmpty {
                result.append(ProfileSectionData(title: l10n.t("sidebar.group.serial"), icon: "cable.connector", profiles: serials))
            }
        } else if filter == "__ssh_config__" {
            let sshCfg = filterProfiles(SSHConfigParser.parseDefaultConfig())
            if !sshCfg.isEmpty {
                result.append(ProfileSectionData(title: l10n.t("sidebar.group.ssh_config"), icon: "network", profiles: sshCfg))
            }
        } else if filter == "__local__" {
            let locals = filterProfiles(Profile.discoverBuiltinLocalProfiles() + configService.config.profiles.filter { $0.type == .local })
            if !locals.isEmpty {
                result.append(ProfileSectionData(title: l10n.t("sidebar.group.local"), icon: "terminal", profiles: locals))
            }
        } else if filter == "__serial__" {
            let serials = filterProfiles(discoverSerialProfiles() + configService.config.profiles.filter { $0.type == .serial })
            if !serials.isEmpty {
                result.append(ProfileSectionData(title: l10n.t("sidebar.group.serial"), icon: "cable.connector", profiles: serials))
            }
        } else if let grp = configService.config.groups.first(where: { $0.id == filter }) {
            let items = filterProfiles(configService.config.profiles.filter { $0.groupID == grp.id })
            if !items.isEmpty {
                result.append(ProfileSectionData(title: grp.name, icon: "folder.fill", profiles: items))
            }
        }

        return result
    }

    private func discoverSerialProfiles() -> [Profile] {
        SerialSession.availablePorts().map { port in
            Profile(
                id: "builtin:serial:\(port)",
                type: .serial,
                name: URL(fileURLWithPath: port).lastPathComponent,
                icon: "cable.connector",
                isBuiltin: true,
                serialOptions: SerialProfileOptions(portPath: port, baudRate: 115200)
            )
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

    private func connectionCard(_ profile: Profile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: profile.resolvedSymbol)
                    .font(.system(size: 16))
                    .foregroundColor(profile.type == .ssh ? .green : scheme.accentColor)
                    .frame(width: 28, height: 28)
                    .background((profile.type == .ssh ? Color.green : scheme.accentColor).opacity(0.14), in: RoundedRectangle(cornerRadius: 7))

                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(profile.subtitle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Text(profile.type.displayName)
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundColor(.secondary)
            }

            // Metadata chips (Jump Host / Port Forwards)
            if let ssh = profile.sshOptions, (!ssh.jumpHost.isEmpty || !ssh.forwardedPorts.isEmpty) {
                HStack(spacing: 6) {
                    if !ssh.jumpHost.isEmpty {
                        Label(ssh.jumpHost, systemImage: "shield.lefthalf.filled")
                            .font(.system(size: 10, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .foregroundColor(.orange)
                            .lineLimit(1)
                    }
                    if !ssh.forwardedPorts.isEmpty {
                        Label("\(ssh.forwardedPorts.count) 转发", systemImage: "arrow.left.arrow.right")
                            .font(.system(size: 10, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.14), in: Capsule())
                            .foregroundColor(.blue)
                    }
                }
            }

            HStack(spacing: 6) {
                Button(action: { workspace.openNewTab(profile: profile) }) {
                    Label(l10n.t("action.connect"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if profile.type == .ssh {
                    Button(action: { workspace.openProfileWithSFTP(profile) }) {
                        Image(systemName: "folder")
                    }
                    .controlSize(.small)
                    .help(l10n.t("action.open_sftp"))
                }

                Spacer()

                if !profile.isBuiltin {
                    Button(action: { workspace.beginEditProfile(profile) }) {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("action.edit"))

                    Button(role: .destructive, action: { configService.deleteProfile(id: profile.id) }) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("action.delete"))
                }
            }
        }
        .padding(12)
        .background(scheme.chromeBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(scheme.borderSubtle, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            workspace.openNewTab(profile: profile)
        }
        .contextMenu {
            Button(l10n.t("action.connect_new_tab")) {
                workspace.openNewTab(profile: profile)
            }
            Button(l10n.t("action.split_right")) {
                workspace.closeSecondaryPage()
                workspace.splitActivePane(direction: .right, profile: profile)
            }
            Button(l10n.t("action.split_down")) {
                workspace.closeSecondaryPage()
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

    private func triggerQuickConnect() {
        let target = ui.quickConnectText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        workspace.quickConnect(target)
        ui.quickConnectText = ""
    }
}
