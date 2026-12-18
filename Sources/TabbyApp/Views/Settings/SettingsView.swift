import SwiftUI
import AppKit
import TabbyCore
import TabbyTerminal

enum SettingsSection: String, CaseIterable, Identifiable {
    case application
    case appearance
    case colorScheme
    case terminal
    case profiles
    case sshKeys
    case portForwards
    case hotkeys
    case vault
    case configFile
    case about

    var id: String { rawValue }

    var l10nKey: String {
        switch self {
        case .application: return "settings.application"
        case .appearance: return "settings.appearance"
        case .colorScheme: return "settings.color_scheme"
        case .terminal: return "settings.terminal"
        case .profiles: return "settings.profiles"
        case .sshKeys: return "settings.ssh_keys"
        case .portForwards: return "forwards.title"
        case .hotkeys: return "settings.hotkeys"
        case .vault: return "settings.vault"
        case .configFile: return "settings.config_file"
        case .about: return "settings.about"
        }
    }

    var icon: String {
        switch self {
        case .application: return "globe"
        case .appearance: return "paintbrush"
        case .colorScheme: return "paintpalette"
        case .terminal: return "terminal"
        case .profiles: return "server.rack"
        case .sshKeys: return "key.fill"
        case .portForwards: return "arrow.left.arrow.right.circle"
        case .hotkeys: return "keyboard"
        case .vault: return "lock.shield"
        case .configFile: return "doc.text"
        case .about: return "info.circle"
        }
    }
}

@MainActor
private final class SettingsUIState: ObservableObject {
    @Published var selectedSection: SettingsSection = .application
    @Published var schemeSearch: String = ""
    @Published var hotkeySearch: String = ""
    @Published var rawConfigText: String = ""
    @Published var rawConfigError: String? = nil
    @Published var editingProfile: Profile? = nil
    @Published var isCreatingProfile: Bool = false

    @Published var vaultPassphrase: String = ""
    @Published var vaultError: String? = nil
    @Published var newSecretType: String = "ssh:password"
    @Published var newSecretKey: String = ""
    @Published var newSecretValue: String = ""
}

struct SettingsView: View {
    @ObservedObject var configService: ConfigService
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var vaultService: VaultService = .shared
    @ObservedObject var l10n: LocalizationService = .shared
    @StateObject private var ui = SettingsUIState()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    var body: some View {
        VStack(spacing: 0) {
            // Popup Sheet Header Bar
            HStack(spacing: 10) {
                Image(systemName: "gearshape.fill")
                    .foregroundColor(scheme.accentColor)
                Text(l10n.t("tab.settings"))
                    .font(.system(size: 15, weight: .semibold))

                Spacer()

                Button(action: { workspace.closeSettings() }) {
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

            HStack(spacing: 0) {
                List(SettingsSection.allCases, selection: $ui.selectedSection) { section in
                    Label(l10n.t(section.l10nKey), systemImage: section.icon)
                        .font(.system(size: 13))
                        .padding(.vertical, 3)
                        .tag(section)
                }
                .listStyle(.sidebar)
                .frame(width: 225)

                Divider().background(scheme.borderSubtle)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        sectionContent
                    }
                    .padding(28)
                    .frame(maxWidth: 880, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(scheme.backgroundRGB.swiftUIColor)
            }
        }
        .background(scheme.backgroundRGB.swiftUIColor)
        .frame(minWidth: 860, idealWidth: 940, minHeight: 580, idealHeight: 660)
        .sheet(item: $ui.editingProfile) { profile in
            ProfileEditorSheet(profile: profile, isNew: ui.isCreatingProfile) { saved in
                configService.saveProfile(saved)
                workspace.showToast("\(l10n.t("action.save")): \(saved.name)")
            }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch ui.selectedSection {
        case .application:
            applicationSection
        case .appearance:
            appearanceSection
        case .colorScheme:
            colorSchemeSection
        case .terminal:
            terminalSection
        case .profiles:
            profilesSection
        case .sshKeys:
            SSHKeyManagerView(workspace: workspace, scheme: scheme, compact: false)
        case .portForwards:
            PortForwardManagerView(workspace: workspace, configService: configService, scheme: scheme, compact: false)
        case .hotkeys:
            hotkeysSection
        case .vault:
            vaultSection
        case .configFile:
            configFileSection
        case .about:
            aboutSection
        }
    }

    private var applicationSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(l10n.t("settings.application")).font(.title2.bold())

            GroupBox(l10n.t("settings.language")) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.t("settings.language")).font(.headline)
                        Text(l10n.t("settings.language_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $configService.config.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                .padding(8)
            }

            GroupBox(l10n.t("settings.general")) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(l10n.t("settings.show_sidebar_startup"), isOn: $configService.config.appearance.showSidebar)
                    Toggle(l10n.t("settings.recover_tabs"), isOn: $configService.config.recoverTabs)
                    Toggle(l10n.t("settings.last_tab_closes"), isOn: $configService.config.appearance.lastTabClosesWindow)
                    Toggle(l10n.t("settings.import_ssh_config"), isOn: $configService.config.ssh.importOpenSSHConfig)
                    Toggle(l10n.t("settings.show_builtin_shells"), isOn: $configService.config.terminal.showBuiltinProfiles)
                }
                .padding(8)
            }

            GroupBox(l10n.t("settings.migration")) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.t("settings.migration")).font(.headline)
                        Text(l10n.t("settings.migration_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(l10n.t("settings.import_now")) {
                        let count = configService.importFromElectronTabbyYAML()
                        if count > 0 {
                            workspace.showToast("已导入 \(count) 项 Tabby 配置")
                        } else {
                            workspace.showToast("未找到原版 Tabby config.yaml", isError: true)
                        }
                    }
                }
                .padding(8)
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(l10n.t("settings.appearance")).font(.title2.bold())

            GroupBox(l10n.t("settings.typography")) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(l10n.t("settings.font_family")).frame(width: 140, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.fontFamily) {
                            ForEach(availableMonospaceFonts(), id: \.self) { font in
                                Text(font).tag(font)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }

                    HStack {
                        Text("\(l10n.t("settings.font_size")): \(Int(configService.config.terminal.fontSize)) pt")
                            .frame(width: 140, alignment: .leading)
                        Slider(value: $configService.config.terminal.fontSize, in: 9...32, step: 1)
                            .frame(width: 240)
                    }

                    HStack {
                        Text(String(format: "%@: %.2f", l10n.t("settings.line_height"), configService.config.terminal.lineHeight))
                            .frame(width: 140, alignment: .leading)
                        Slider(value: $configService.config.terminal.lineHeight, in: 1.0...1.6, step: 0.05)
                            .frame(width: 240)
                    }
                }
                .padding(8)
            }

            GroupBox(l10n.t("settings.cursor_window")) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(l10n.t("settings.cursor_shape")).frame(width: 140, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.cursorShape) {
                            ForEach(CursorShape.allCases, id: \.self) { shape in
                                Text(shape.displayName).tag(shape)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 280)
                    }

                    Toggle(l10n.t("settings.cursor_blink"), isOn: $configService.config.terminal.cursorBlink)

                    HStack {
                        Text(l10n.t("settings.tabs_location")).frame(width: 140, alignment: .leading)
                        Picker("", selection: $configService.config.appearance.tabsLocation) {
                            ForEach(TabLocation.allCases, id: \.self) { loc in
                                Text(loc.displayName).tag(loc)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 280)
                    }

                    Toggle(l10n.t("settings.vibrancy"), isOn: $configService.config.appearance.vibrancy)

                    HStack {
                        Text("\(l10n.t("settings.opacity")): \(Int(configService.config.appearance.opacity * 100))%")
                            .frame(width: 140, alignment: .leading)
                        Slider(value: $configService.config.appearance.opacity, in: 0.45...1.0, step: 0.05)
                            .frame(width: 240)
                    }
                }
                .padding(8)
            }
        }
    }

    private var colorSchemeSection: some View {
        let filtered = ColorSchemeRegistry.shared.search(ui.schemeSearch)
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("\(l10n.t("settings.color_scheme")) (\(ColorSchemeRegistry.shared.schemes.count))")
                    .font(.title2.bold())
                Spacer()
                TextField(l10n.t("settings.filter_schemes"), text: $ui.schemeSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }

            colorSchemePreviewCard(scheme)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                ForEach(filtered) { item in
                    let isSelected = (item.name == configService.config.appearance.colorSchemeName)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(item.foregroundRGB.swiftUIColor)
                                .lineLimit(1)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(item.accentColor)
                            }
                        }
                        HStack(spacing: 3) {
                            ForEach(0..<8, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(item.ansiRGBPalette[i].swiftUIColor)
                                    .frame(height: 10)
                            }
                        }
                    }
                    .padding(10)
                    .background(item.backgroundRGB.swiftUIColor, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? item.accentColor : Color.gray.opacity(0.3), lineWidth: isSelected ? 2 : 1)
                    )
                    .onTapGesture {
                        configService.config.appearance.colorSchemeName = item.name
                    }
                }
            }
        }
    }

    private func colorSchemePreviewCard(_ s: TerminalColorScheme) -> some View {
        let palette = s.ansiRGBPalette
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("user@macbook").foregroundColor(palette[2].swiftUIColor).bold()
                Text("~/projects/tabby-swift").foregroundColor(palette[4].swiftUIColor).bold()
                Text("git:(main)").foregroundColor(palette[1].swiftUIColor)
                Text("ssh prod-server").foregroundColor(s.foregroundRGB.swiftUIColor)
            }
            HStack(spacing: 6) {
                Text("Connected via Native ARM64").foregroundColor(palette[6].swiftUIColor)
                Text("[120Hz CoreText • SFTP Ready]").foregroundColor(palette[3].swiftUIColor)
            }
            HStack(spacing: 4) {
                ForEach(0..<16, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(palette[i].swiftUIColor)
                        .frame(width: 22, height: 14)
                }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 13, design: .monospaced))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(s.backgroundRGB.swiftUIColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(s.borderSubtle, lineWidth: 1))
    }

    private var terminalSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(l10n.t("settings.terminal")).font(.title2.bold())

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(l10n.t("settings.scrollback")).frame(width: 180, alignment: .leading)
                        TextField("", value: $configService.config.terminal.scrollbackLines, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                    }

                    HStack {
                        Text(l10n.t("settings.bell")).frame(width: 180, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.bell) {
                            ForEach(BellMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }

                    HStack {
                        Text(l10n.t("settings.alt_is_meta")).frame(width: 180, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.altIsMeta) {
                            ForEach(OptionAsMetaMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    Toggle(l10n.t("settings.copy_on_select"), isOn: $configService.config.terminal.copyOnSelect)
                    Toggle(
                        l10n.t("settings.right_click_paste"),
                        isOn: Binding(
                            get: { configService.config.terminal.rightClickAction == "paste" },
                            set: { configService.config.terminal.rightClickAction = $0 ? "paste" : "menu" }
                        )
                    )
                    Toggle(l10n.t("settings.paste_middle"), isOn: $configService.config.terminal.pasteOnMiddleClick)
                    Toggle(l10n.t("settings.bracketed_paste"), isOn: $configService.config.terminal.bracketedPaste)
                    Toggle(l10n.t("settings.linkify"), isOn: $configService.config.terminal.linkifyEnabled)
                    Toggle(l10n.t("settings.auto_sudo"), isOn: $configService.config.terminal.autoSudoPassword)
                }
                .padding(8)
            }
        }
    }

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(l10n.t("settings.profiles")).font(.title2.bold())
                Spacer()
                Menu("+ \(l10n.t("sidebar.new_profile"))") {
                    Button("SSH") {
                        ui.isCreatingProfile = true
                        ui.editingProfile = Profile(type: .ssh, name: "New SSH", disableDynamicTitle: true, sshOptions: SSHProfileOptions())
                    }
                    Button("Local Shell") {
                        ui.isCreatingProfile = true
                        ui.editingProfile = Profile(type: .local, name: "Local Shell", localOptions: LocalProfileOptions())
                    }
                    Button("Telnet") {
                        ui.isCreatingProfile = true
                        ui.editingProfile = Profile(type: .telnet, name: "New Telnet", telnetOptions: TelnetProfileOptions())
                    }
                    Button("Serial") {
                        ui.isCreatingProfile = true
                        let firstPort = SerialSession.availablePorts().first ?? "/dev/cu.usbserial"
                        ui.editingProfile = Profile(type: .serial, name: "New Serial", serialOptions: SerialProfileOptions(portPath: firstPort))
                    }
                }
                .menuStyle(.borderedButton)
                .fixedSize()
            }

            GroupBox("\(l10n.t("settings.saved_profiles")) (\(configService.config.profiles.count))") {
                if configService.config.profiles.isEmpty {
                    Text(l10n.t("sidebar.no_connections"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(12)
                } else {
                    VStack(spacing: 6) {
                        ForEach(configService.config.profiles) { profile in
                            HStack(spacing: 10) {
                                Image(systemName: profile.resolvedSymbol)
                                    .foregroundColor(scheme.accentColor)
                                    .frame(width: 20)
                                VStack(alignment: .leading) {
                                    Text(profile.name).font(.system(size: 13, weight: .medium))
                                    Text(profile.subtitle).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button(l10n.t("action.connect")) { workspace.openNewTab(profile: profile) }
                                    .controlSize(.small)
                                Button(l10n.t("action.edit")) {
                                    ui.isCreatingProfile = false
                                    ui.editingProfile = profile
                                }
                                .controlSize(.small)
                                Button(role: .destructive) {
                                    configService.deleteProfile(id: profile.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 4)
                            Divider()
                        }
                    }
                    .padding(6)
                }
            }

            let sshConfigProfiles = SSHConfigParser.parseDefaultConfig()
            if !sshConfigProfiles.isEmpty {
                GroupBox("\(l10n.t("sidebar.group.ssh_config")) (\(sshConfigProfiles.count))") {
                    VStack(spacing: 6) {
                        ForEach(sshConfigProfiles) { profile in
                            HStack {
                                Image(systemName: "network").foregroundColor(.secondary)
                                VStack(alignment: .leading) {
                                    Text(profile.name).font(.system(size: 13))
                                    Text(profile.subtitle).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button(l10n.t("action.connect")) { workspace.openNewTab(profile: profile) }
                                    .controlSize(.small)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    private var hotkeysSection: some View {
        let filtered = HotkeyRegistry.descriptions.filter {
            ui.hotkeySearch.isEmpty ||
            $0.name.localizedCaseInsensitiveContains(ui.hotkeySearch) ||
            $0.category.localizedCaseInsensitiveContains(ui.hotkeySearch)
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(l10n.t("settings.hotkeys")).font(.title2.bold())
                Spacer()
                TextField(l10n.t("settings.search_hotkeys"), text: $ui.hotkeySearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            VStack(spacing: 0) {
                ForEach(filtered) { item in
                    let keys = configService.config.hotkeys[item.id] ?? HotkeyRegistry.defaultMacOSBindings[item.id] ?? []
                    HStack {
                        Text(item.category)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .frame(width: 90, alignment: .leading)
                        Text(item.name)
                            .font(.system(size: 13))
                        Spacer()
                        ForEach(keys, id: \.self) { key in
                            Text(key)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    Divider()
                }
            }
            .background(scheme.chromeBackground.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var vaultSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(l10n.t("settings.vault_title")).font(.title2.bold())
            Text(l10n.t("settings.vault_desc"))
                .font(.caption)
                .foregroundColor(.secondary)

            if let vaultError = ui.vaultError {
                Text(vaultError).foregroundColor(.red).font(.caption)
            }

            if !vaultService.isEnabled {
                GroupBox("Enable Vault") {
                    HStack {
                        SecureField("Master passphrase...", text: $ui.vaultPassphrase)
                            .textFieldStyle(.roundedBorder)
                        Button("Enable") {
                            guard !ui.vaultPassphrase.isEmpty else { return }
                            do {
                                try vaultService.enable(passphrase: ui.vaultPassphrase)
                                ui.vaultPassphrase = ""
                                ui.vaultError = nil
                            } catch {
                                ui.vaultError = error.localizedDescription
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(8)
                }
            } else if !vaultService.isUnlocked {
                GroupBox("Vault Locked") {
                    HStack {
                        SecureField("Passphrase...", text: $ui.vaultPassphrase)
                            .textFieldStyle(.roundedBorder)
                        Button("Unlock") {
                            do {
                                try vaultService.unlock(passphrase: ui.vaultPassphrase)
                                ui.vaultPassphrase = ""
                                ui.vaultError = nil
                            } catch {
                                ui.vaultError = error.localizedDescription
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(8)
                }
            } else {
                HStack {
                    Label("Vault Unlocked", systemImage: "lock.open.fill").foregroundColor(.green)
                    Spacer()
                    Button("Lock") { vaultService.lock() }
                    Button("Disable", role: .destructive) { vaultService.disable() }
                }

                GroupBox("Add Secret") {
                    HStack(spacing: 8) {
                        Picker("", selection: $ui.newSecretType) {
                            Text("SSH Password").tag("ssh:password")
                            Text("Sudo Password").tag("sudo:password")
                            Text("Generic").tag("generic")
                        }
                        .labelsHidden()
                        .frame(width: 130)

                        TextField("user@host:22 / sudo", text: $ui.newSecretKey)
                            .textFieldStyle(.roundedBorder)
                        SecureField("Secret", text: $ui.newSecretValue)
                            .textFieldStyle(.roundedBorder)
                        Button(l10n.t("action.save")) {
                            guard !ui.newSecretKey.isEmpty && !ui.newSecretValue.isEmpty else { return }
                            try? vaultService.addOrUpdateSecret(type: ui.newSecretType, key: ui.newSecretKey, value: ui.newSecretValue)
                            ui.newSecretKey = ""
                            ui.newSecretValue = ""
                        }
                    }
                    .padding(8)
                }

                GroupBox("Secrets (\(vaultService.secrets.count))") {
                    VStack(spacing: 6) {
                        ForEach(vaultService.secrets) { secret in
                            HStack {
                                Text(secret.type)
                                    .font(.caption.monospaced())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                                Text(secret.key).font(.system(size: 13, design: .monospaced))
                                Spacer()
                                Button(role: .destructive) {
                                    try? vaultService.removeSecret(id: secret.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    private var configFileSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l10n.t("settings.config_file")).font(.title2.bold())
                Spacer()
                Button(l10n.t("settings.reveal_finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([configService.configFileURL])
                }
                Button(l10n.t("settings.save_apply")) {
                    do {
                        try configService.applyRawJSON(ui.rawConfigText)
                        ui.rawConfigError = nil
                        workspace.showToast(l10n.t("action.save"))
                    } catch {
                        ui.rawConfigError = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
            }

            Text(configService.configFileURL.path)
                .font(.caption.monospaced())
                .foregroundColor(.secondary)

            if let rawConfigError = ui.rawConfigError {
                Text("JSON Error: \(rawConfigError)").foregroundColor(.red).font(.caption)
            }

            TextEditor(text: $ui.rawConfigText)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 420)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(scheme.borderSubtle, lineWidth: 1))
                .onAppear {
                    ui.rawConfigText = configService.rawJSONString()
                }
        }
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 44))
                    .foregroundColor(scheme.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("TabbySwift").font(.title.bold())
                    Text("macOS Apple Silicon (ARM64) 原生高速终端与 SSH 管理器")
                        .foregroundColor(.secondary)
                    Text("Version 1.1.0 • Swift 6 • AppKit + CoreText + SwiftUI")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func availableMonospaceFonts() -> [String] {
        let preferred = ["Menlo", "SF Mono", "JetBrains Mono", "Fira Code", "MesloLGS NF", "Hack", "Cascadia Code", "Monaco", "Courier New"]
        let allFamilies = NSFontManager.shared.availableFontFamilies
        var result: [String] = []
        for p in preferred where allFamilies.contains(p) {
            result.append(p)
        }
        for fam in allFamilies.sorted() {
            if !result.contains(fam),
               let font = NSFont(name: fam, size: 13),
               font.isFixedPitch {
                result.append(fam)
            }
        }
        if result.isEmpty { result = ["Menlo", "Monaco"] }
        return result
    }
}
