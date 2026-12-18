import SwiftUI
import AppKit
import TabbyCore
import TabbyTerminal

enum SettingsSection: String, CaseIterable, Identifiable {
    case application = "Application"
    case appearance = "Appearance"
    case colorScheme = "Color Scheme"
    case terminal = "Terminal"
    case profiles = "Profiles & Connections"
    case hotkeys = "Hotkeys"
    case vault = "Vault"
    case configFile = "Config File"
    case about = "About"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .application: return "app.badge"
        case .appearance: return "paintbrush"
        case .colorScheme: return "paintpalette"
        case .terminal: return "terminal"
        case .profiles: return "person.crop.rectangle.stack"
        case .hotkeys: return "keyboard"
        case .vault: return "lock.shield"
        case .configFile: return "doc.text"
        case .about: return "info.circle"
        }
    }
}

@MainActor
private final class SettingsUIState: ObservableObject {
    @Published var selectedSection: SettingsSection = .appearance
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
    @StateObject private var ui = SettingsUIState()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsSection.allCases, selection: $ui.selectedSection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .font(.system(size: 13))
                    .padding(.vertical, 3)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .frame(width: 220)

            Divider().background(scheme.borderSubtle)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    sectionContent
                }
                .padding(28)
                .frame(maxWidth: 820, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(scheme.backgroundRGB.swiftUIColor)
        }
        .sheet(item: $ui.editingProfile) { profile in
            ProfileEditorSheet(profile: profile, isNew: ui.isCreatingProfile) { saved in
                configService.saveProfile(saved)
                workspace.showToast("Saved profile \"\(saved.name)\"")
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
            Text("Application").font(.title2.bold())

            GroupBox("General") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Recover tabs on startup", isOn: $configService.config.recoverTabs)
                    Toggle("Close window when last tab closes", isOn: $configService.config.appearance.lastTabClosesWindow)
                    Toggle("Import ~/.ssh/config hosts automatically", isOn: $configService.config.ssh.importOpenSSHConfig)
                    Toggle("Show built-in macOS shells", isOn: $configService.config.terminal.showBuiltinProfiles)
                }
                .padding(8)
            }

            GroupBox("Migration from Electron Tabby") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Import settings from Tabby config.yaml")
                            .font(.headline)
                        Text("Reads font family and size from ~/Library/Application Support/tabby/config.yaml")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Import Now") {
                        let count = configService.importFromElectronTabbyYAML()
                        if count > 0 {
                            workspace.showToast("Imported \(count) settings from Tabby config.yaml")
                        } else {
                            workspace.showToast("No Electron Tabby config.yaml found", isError: true)
                        }
                    }
                }
                .padding(8)
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Appearance").font(.title2.bold())

            GroupBox("Typography") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Font Family").frame(width: 140, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.fontFamily) {
                            ForEach(availableMonospaceFonts(), id: \.self) { font in
                                Text(font).tag(font)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }

                    HStack {
                        Text("Font Size: \(Int(configService.config.terminal.fontSize)) pt")
                            .frame(width: 140, alignment: .leading)
                        Slider(value: $configService.config.terminal.fontSize, in: 9...32, step: 1)
                            .frame(width: 240)
                    }

                    HStack {
                        Text(String(format: "Line Height: %.2f", configService.config.terminal.lineHeight))
                            .frame(width: 140, alignment: .leading)
                        Slider(value: $configService.config.terminal.lineHeight, in: 1.0...1.6, step: 0.05)
                            .frame(width: 240)
                    }
                }
                .padding(8)
            }

            GroupBox("Cursor & Window") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Cursor Shape").frame(width: 140, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.cursorShape) {
                            ForEach(CursorShape.allCases, id: \.self) { shape in
                                Text(shape.displayName).tag(shape)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 280)
                    }

                    Toggle("Blink cursor", isOn: $configService.config.terminal.cursorBlink)

                    HStack {
                        Text("Tabs Location").frame(width: 140, alignment: .leading)
                        Picker("", selection: $configService.config.appearance.tabsLocation) {
                            ForEach(TabLocation.allCases, id: \.self) { loc in
                                Text(loc.displayName).tag(loc)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 280)
                    }

                    Toggle("macOS Vibrancy (Frosted Glass)", isOn: $configService.config.appearance.vibrancy)

                    HStack {
                        Text("Opacity: \(Int(configService.config.appearance.opacity * 100))%")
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
                Text("Color Scheme (\(ColorSchemeRegistry.shared.schemes.count) built-in)")
                    .font(.title2.bold())
                Spacer()
                TextField("Filter color schemes...", text: $ui.schemeSearch)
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
                Text("swift build -c release").foregroundColor(s.foregroundRGB.swiftUIColor)
            }
            HStack(spacing: 6) {
                Text("Building for production...").foregroundColor(palette[6].swiftUIColor)
                Text("[ARM64 Native • 120Hz CoreText]").foregroundColor(palette[3].swiftUIColor)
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
            Text("Terminal").font(.title2.bold())

            GroupBox("Behavior") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Scrollback Lines").frame(width: 160, alignment: .leading)
                        TextField("", value: $configService.config.terminal.scrollbackLines, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                    }

                    HStack {
                        Text("Terminal Bell").frame(width: 160, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.bell) {
                            ForEach(BellMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }

                    HStack {
                        Text("Option Key as Meta").frame(width: 160, alignment: .leading)
                        Picker("", selection: $configService.config.terminal.altIsMeta) {
                            ForEach(OptionAsMetaMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    Toggle("Copy text automatically on selection", isOn: $configService.config.terminal.copyOnSelect)
                    Toggle("Paste on middle click", isOn: $configService.config.terminal.pasteOnMiddleClick)
                    Toggle("Bracketed paste mode", isOn: $configService.config.terminal.bracketedPaste)
                    Toggle("Cmd+Click URLs & file paths (Linkifier)", isOn: $configService.config.terminal.linkifyEnabled)
                    Toggle("Auto-fill sudo password from Vault", isOn: $configService.config.terminal.autoSudoPassword)
                }
                .padding(8)
            }
        }
    }

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Profiles & Connections").font(.title2.bold())
                Spacer()
                Menu("+ New Profile") {
                    Button("SSH Connection") {
                        ui.isCreatingProfile = true
                        ui.editingProfile = Profile(type: .ssh, name: "New SSH Server", disableDynamicTitle: true, sshOptions: SSHProfileOptions())
                    }
                    Button("Local Shell") {
                        ui.isCreatingProfile = true
                        ui.editingProfile = Profile(type: .local, name: "Custom Shell", localOptions: LocalProfileOptions())
                    }
                    Button("Telnet Connection") {
                        ui.isCreatingProfile = true
                        ui.editingProfile = Profile(type: .telnet, name: "New Telnet", telnetOptions: TelnetProfileOptions())
                    }
                    Button("Serial Port") {
                        ui.isCreatingProfile = true
                        let firstPort = SerialSession.availablePorts().first ?? "/dev/cu.usbserial"
                        ui.editingProfile = Profile(type: .serial, name: "New Serial", serialOptions: SerialProfileOptions(portPath: firstPort))
                    }
                }
                .menuStyle(.borderedButton)
                .fixedSize()
            }

            GroupBox("Saved Profiles (\(configService.config.profiles.count))") {
                if configService.config.profiles.isEmpty {
                    Text("No custom profiles yet. Click \"+ New Profile\" to add SSH, Telnet, Serial, or Local Shell profiles.")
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
                                Button("Launch") { workspace.openNewTab(profile: profile) }
                                    .controlSize(.small)
                                Button("Edit") {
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
                GroupBox("Imported from ~/.ssh/config (\(sshConfigProfiles.count))") {
                    VStack(spacing: 6) {
                        ForEach(sshConfigProfiles) { profile in
                            HStack {
                                Image(systemName: "network").foregroundColor(.secondary)
                                VStack(alignment: .leading) {
                                    Text(profile.name).font(.system(size: 13))
                                    Text(profile.subtitle).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("Connect") { workspace.openNewTab(profile: profile) }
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
                Text("Hotkeys (macOS)").font(.title2.bold())
                Spacer()
                TextField("Search hotkeys...", text: $ui.hotkeySearch)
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
            Text("Encrypted Vault (AES-256-GCM)").font(.title2.bold())
            Text("Securely store SSH passwords and sudo credentials encrypted with PBKDF2-HMAC-SHA256 + AES-256-GCM.")
                .font(.caption)
                .foregroundColor(.secondary)

            if let vaultError = ui.vaultError {
                Text(vaultError).foregroundColor(.red).font(.caption)
            }

            if !vaultService.isEnabled {
                GroupBox("Enable Vault") {
                    HStack {
                        SecureField("Choose master passphrase...", text: $ui.vaultPassphrase)
                            .textFieldStyle(.roundedBorder)
                        Button("Enable Vault") {
                            guard !ui.vaultPassphrase.isEmpty else { return }
                            do {
                                try vaultService.enable(passphrase: ui.vaultPassphrase)
                                ui.vaultPassphrase = ""
                                ui.vaultError = nil
                                workspace.showToast("Encrypted Vault enabled")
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
                        SecureField("Enter master passphrase to unlock...", text: $ui.vaultPassphrase)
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
                    Label("Vault Unlocked", systemImage: "lock.open.fill")
                        .foregroundColor(.green)
                    Spacer()
                    Button("Lock Vault") { vaultService.lock() }
                    Button("Disable Vault", role: .destructive) { vaultService.disable() }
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

                        TextField("Key (e.g. user@host:22 or sudo)", text: $ui.newSecretKey)
                            .textFieldStyle(.roundedBorder)
                        SecureField("Secret value", text: $ui.newSecretValue)
                            .textFieldStyle(.roundedBorder)
                        Button("Add") {
                            guard !ui.newSecretKey.isEmpty && !ui.newSecretValue.isEmpty else { return }
                            try? vaultService.addOrUpdateSecret(type: ui.newSecretType, key: ui.newSecretKey, value: ui.newSecretValue)
                            ui.newSecretKey = ""
                            ui.newSecretValue = ""
                        }
                    }
                    .padding(8)
                }

                GroupBox("Stored Secrets (\(vaultService.secrets.count))") {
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
                Text("Config File").font(.title2.bold())
                Spacer()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([configService.configFileURL])
                }
                Button("Save & Apply") {
                    do {
                        try configService.applyRawJSON(ui.rawConfigText)
                        ui.rawConfigError = nil
                        workspace.showToast("Configuration saved")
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
                    Text("TabbySwift")
                        .font(.title.bold())
                    Text("Native macOS Apple Silicon (ARM64) Terminal Emulator")
                        .foregroundColor(.secondary)
                    Text("Version 1.0.0 • Pure Swift 6 • AppKit + CoreText + SwiftUI")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }
            }

            GroupBox("Native Architecture Highlights") {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Zero Electron / Zero Chromium — Native ARM64 binary", systemImage: "bolt.fill")
                    Label("120Hz ProMotion CoreText renderer with batched glyph & background runs", systemImage: "cpu")
                    Label("Direct Darwin forkpty() + DispatchSourceRead non-blocking PTY I/O", systemImage: "terminal")
                    Label("Built-in SSH + SFTP browser, RFC 854 Telnet (Network.framework), and Native Serial", systemImage: "network")
                    Label("191 bundled Tabby community color schemes + AES-256-GCM CryptoKit Vault", systemImage: "lock.shield")
                }
                .font(.system(size: 13))
                .padding(8)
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
