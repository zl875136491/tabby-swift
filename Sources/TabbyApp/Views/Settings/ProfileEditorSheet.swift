import SwiftUI
import TabbyCore
import TabbyTerminal

@MainActor
private final class ProfileEditorViewModel: ObservableObject {
    @Published var profile: Profile
    @Published var groupID: String
    @Published var localCommand: String
    @Published var localArgs: String
    @Published var localCwd: String

    @Published var sshHost: String
    @Published var sshPort: Int
    @Published var sshUser: String
    @Published var sshAuth: SSHAuthMethod
    @Published var sshPassword: String
    @Published var sshKeyPath: String
    @Published var sshJumpHost: String
    @Published var sshAgentForward: Bool
    @Published var sshX11Forward: Bool
    @Published var sshKeepalive: Int
    @Published var sshForwards: [PortForwardConfig]

    @Published var telnetHost: String
    @Published var telnetPort: Int

    @Published var serialPort: String
    @Published var serialBaud: Int
    @Published var serialDataBits: Int
    @Published var serialStopBits: Int
    @Published var serialParity: SerialParity
    @Published var serialLocalEcho: Bool
    @Published var serialNewline: SerialNewlineMode

    init(profile: Profile) {
        self.profile = profile
        self.groupID = profile.groupID ?? ""

        let loc = profile.localOptions ?? LocalProfileOptions()
        self.localCommand = loc.command
        self.localArgs = loc.args.joined(separator: " ")
        self.localCwd = loc.cwd

        let ssh = profile.sshOptions ?? SSHProfileOptions()
        self.sshHost = ssh.host
        self.sshPort = ssh.port
        self.sshUser = ssh.user
        self.sshAuth = ssh.authMethod
        let accountKey = "\(ssh.user)@\(ssh.host):\(ssh.port)"
        self.sshPassword = ssh.host.isEmpty ? "" : (KeychainService.getPassword(account: accountKey) ?? "")
        self.sshKeyPath = ssh.privateKeyPaths.first ?? ""
        self.sshJumpHost = ssh.jumpHost
        self.sshAgentForward = ssh.agentForward
        self.sshX11Forward = ssh.x11Forward
        self.sshKeepalive = ssh.keepaliveInterval
        self.sshForwards = ssh.forwardedPorts

        let tel = profile.telnetOptions ?? TelnetProfileOptions()
        self.telnetHost = tel.host
        self.telnetPort = tel.port

        let ser = profile.serialOptions ?? SerialProfileOptions()
        self.serialPort = ser.portPath
        self.serialBaud = ser.baudRate
        self.serialDataBits = ser.dataBits
        self.serialStopBits = ser.stopBits
        self.serialParity = ser.parity
        self.serialLocalEcho = ser.localEcho
        self.serialNewline = ser.newlineMode
    }

    func buildProfile() -> Profile {
        var updated = profile
        updated.groupID = groupID.isEmpty ? nil : groupID

        switch updated.type {
        case .local:
            let parsedArgs = localArgs.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            updated.localOptions = LocalProfileOptions(command: localCommand, args: parsedArgs, cwd: localCwd)
        case .ssh:
            updated.sshOptions = SSHProfileOptions(
                host: sshHost.trimmingCharacters(in: .whitespaces),
                port: sshPort,
                user: sshUser.trimmingCharacters(in: .whitespaces),
                authMethod: sshAuth,
                privateKeyPaths: sshKeyPath.isEmpty ? [] : [sshKeyPath],
                jumpHost: sshJumpHost,
                agentForward: sshAgentForward,
                x11Forward: sshX11Forward,
                keepaliveInterval: sshKeepalive,
                forwardedPorts: sshForwards
            )
            let accountKey = "\(sshUser.trimmingCharacters(in: .whitespaces))@\(sshHost.trimmingCharacters(in: .whitespaces)):\(sshPort)"
            if !sshPassword.isEmpty {
                _ = KeychainService.savePassword(sshPassword, account: accountKey)
            }
        case .telnet:
            updated.telnetOptions = TelnetProfileOptions(host: telnetHost, port: telnetPort)
        case .serial:
            updated.serialOptions = SerialProfileOptions(
                portPath: serialPort,
                baudRate: serialBaud,
                dataBits: serialDataBits,
                stopBits: serialStopBits,
                parity: serialParity,
                localEcho: serialLocalEcho,
                newlineMode: serialNewline
            )
        }
        return updated
    }
}

struct ProfileEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @StateObject private var vm: ProfileEditorViewModel
    @ObservedObject var configService: ConfigService = .shared
    @ObservedObject var keyManager: SSHKeyManager = .shared
    @ObservedObject var l10n: LocalizationService = .shared
    let isNew: Bool
    let onSave: (Profile) -> Void

    init(profile: Profile, isNew: Bool, onSave: @escaping (Profile) -> Void) {
        self._vm = StateObject(wrappedValue: ProfileEditorViewModel(profile: profile))
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "\(l10n.t("profile.new_title")) (\(vm.profile.type.displayName))" : l10n.t("profile.edit_title"))
                .font(.title3.bold())

            Form {
                TextField(l10n.t("profile.name"), text: $vm.profile.name)

                Picker(l10n.t("profile.group"), selection: $vm.groupID) {
                    Text(l10n.t("profile.no_group")).tag("")
                    ForEach(configService.config.groups) { grp in
                        Text(grp.name).tag(grp.id)
                    }
                }

                Toggle(l10n.t("profile.disable_dynamic_title"), isOn: $vm.profile.disableDynamicTitle)

                switch vm.profile.type {
                case .local:
                    TextField(l10n.t("profile.local.command"), text: $vm.localCommand)
                    TextField(l10n.t("profile.local.args"), text: $vm.localArgs)
                    TextField(l10n.t("profile.local.cwd"), text: $vm.localCwd)

                case .ssh:
                    TextField(l10n.t("profile.ssh.host"), text: $vm.sshHost)
                    TextField(l10n.t("profile.ssh.port"), value: $vm.sshPort, format: .number)
                    TextField(l10n.t("profile.ssh.user"), text: $vm.sshUser)
                    Picker(l10n.t("profile.ssh.auth"), selection: $vm.sshAuth) {
                        ForEach(SSHAuthMethod.allCases, id: \.self) { m in
                            Text(m.displayName).tag(m)
                        }
                    }

                    SecureField(l10n.t("profile.ssh.password"), text: $vm.sshPassword)

                    // Direct Picker from SSHKeyManager!
                    Picker(l10n.t("profile.ssh.key"), selection: $vm.sshKeyPath) {
                        Text(l10n.t("profile.ssh.key_none")).tag("")
                        ForEach(keyManager.keys) { key in
                            Text("\(key.name) (\(key.keyType))").tag(key.privateKeyPath)
                        }
                    }

                    TextField(l10n.t("profile.ssh.key_custom"), text: $vm.sshKeyPath)
                    TextField(l10n.t("profile.ssh.jumphost"), text: $vm.sshJumpHost)
                    TextField(l10n.t("profile.ssh.keepalive"), value: $vm.sshKeepalive, format: .number)
                    Toggle(l10n.t("profile.ssh.agent_forward"), isOn: $vm.sshAgentForward)
                    Toggle(l10n.t("profile.ssh.x11_forward"), isOn: $vm.sshX11Forward)

                    Section("\(l10n.t("profile.ssh.port_forwards")) (\(vm.sshForwards.count))") {
                        ForEach($vm.sshForwards) { $pf in
                            HStack(spacing: 6) {
                                Picker("", selection: $pf.type) {
                                    Text("-L").tag(PortForwardType.local)
                                    Text("-R").tag(PortForwardType.remote)
                                    Text("-D").tag(PortForwardType.dynamic)
                                }
                                .labelsHidden()
                                .frame(width: 55)
                                TextField("Bind", value: $pf.bindPort, format: .number).frame(width: 65)
                                if pf.type != .dynamic {
                                    Text("→")
                                    TextField("Target", text: $pf.targetAddress).frame(width: 110)
                                    TextField("Port", value: $pf.targetPort, format: .number).frame(width: 65)
                                }
                                Button(role: .destructive) {
                                    vm.sshForwards.removeAll { $0.id == pf.id }
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        Button(l10n.t("profile.ssh.add_forward")) {
                            vm.sshForwards.append(PortForwardConfig())
                        }
                    }

                case .telnet:
                    TextField(l10n.t("profile.telnet.host"), text: $vm.telnetHost)
                    TextField(l10n.t("profile.ssh.port"), value: $vm.telnetPort, format: .number)

                case .serial:
                    TextField(l10n.t("profile.serial.port"), text: $vm.serialPort)
                    Picker(l10n.t("profile.serial.baud"), selection: $vm.serialBaud) {
                        ForEach(SerialProfileOptions.standardBaudRates, id: \.self) { b in
                            Text("\(b)").tag(b)
                        }
                    }
                    Picker(l10n.t("profile.serial.databits"), selection: $vm.serialDataBits) {
                        ForEach([5, 6, 7, 8], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker(l10n.t("profile.serial.stopbits"), selection: $vm.serialStopBits) {
                        ForEach([1, 2], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker(l10n.t("profile.serial.parity"), selection: $vm.serialParity) {
                        ForEach(SerialParity.allCases, id: \.self) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                    Picker(l10n.t("profile.serial.newline"), selection: $vm.serialNewline) {
                        ForEach(SerialNewlineMode.allCases, id: \.self) { n in
                            Text(n.rawValue).tag(n)
                        }
                    }
                    Toggle(l10n.t("profile.serial.echo"), isOn: $vm.serialLocalEcho)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button(l10n.t("action.cancel")) { dismiss() }
                Button(l10n.t("action.save")) {
                    onSave(vm.buildProfile())
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 580)
    }
}
