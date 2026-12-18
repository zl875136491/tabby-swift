import SwiftUI
import TabbyCore
import TabbyTerminal

@MainActor
private final class ProfileEditorViewModel: ObservableObject {
    @Published var profile: Profile
    @Published var localCommand: String
    @Published var localArgs: String
    @Published var localCwd: String

    @Published var sshHost: String
    @Published var sshPort: Int
    @Published var sshUser: String
    @Published var sshAuth: SSHAuthMethod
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
        let loc = profile.localOptions ?? LocalProfileOptions()
        self.localCommand = loc.command
        self.localArgs = loc.args.joined(separator: " ")
        self.localCwd = loc.cwd

        let ssh = profile.sshOptions ?? SSHProfileOptions()
        self.sshHost = ssh.host
        self.sshPort = ssh.port
        self.sshUser = ssh.user
        self.sshAuth = ssh.authMethod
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
        switch updated.type {
        case .local:
            let parsedArgs = localArgs.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            updated.localOptions = LocalProfileOptions(command: localCommand, args: parsedArgs, cwd: localCwd)
        case .ssh:
            updated.sshOptions = SSHProfileOptions(
                host: sshHost,
                port: sshPort,
                user: sshUser,
                authMethod: sshAuth,
                privateKeyPaths: sshKeyPath.isEmpty ? [] : [sshKeyPath],
                jumpHost: sshJumpHost,
                agentForward: sshAgentForward,
                x11Forward: sshX11Forward,
                keepaliveInterval: sshKeepalive,
                forwardedPorts: sshForwards
            )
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
    let isNew: Bool
    let onSave: (Profile) -> Void

    init(profile: Profile, isNew: Bool, onSave: @escaping (Profile) -> Void) {
        self._vm = StateObject(wrappedValue: ProfileEditorViewModel(profile: profile))
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "New \(vm.profile.type.displayName) Profile" : "Edit Profile")
                .font(.title3.bold())

            Form {
                TextField("Profile Name", text: $vm.profile.name)
                Toggle("Disable dynamic terminal title", isOn: $vm.profile.disableDynamicTitle)

                switch vm.profile.type {
                case .local:
                    TextField("Shell / Command", text: $vm.localCommand)
                    TextField("Arguments", text: $vm.localArgs)
                    TextField("Working Directory", text: $vm.localCwd)

                case .ssh:
                    TextField("Host / IP", text: $vm.sshHost)
                    TextField("Port", value: $vm.sshPort, format: .number)
                    TextField("Username", text: $vm.sshUser)
                    Picker("Auth Method", selection: $vm.sshAuth) {
                        ForEach(SSHAuthMethod.allCases, id: \.self) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                    TextField("Private Key Path (e.g. ~/.ssh/id_ed25519)", text: $vm.sshKeyPath)
                    TextField("Jump Host (ProxyJump, optional)", text: $vm.sshJumpHost)
                    TextField("Keepalive Interval (sec)", value: $vm.sshKeepalive, format: .number)
                    Toggle("Forward SSH Agent (-A)", isOn: $vm.sshAgentForward)
                    Toggle("Forward X11 (-X)", isOn: $vm.sshX11Forward)

                    Section("Port Forwarding (\(vm.sshForwards.count))") {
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
                                    TextField("Target Host", text: $pf.targetAddress).frame(width: 110)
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
                        Button("+ Add Port Forward") {
                            vm.sshForwards.append(PortForwardConfig())
                        }
                    }

                case .telnet:
                    TextField("Host / IP", text: $vm.telnetHost)
                    TextField("Port", value: $vm.telnetPort, format: .number)

                case .serial:
                    TextField("Device Path", text: $vm.serialPort)
                    Picker("Baud Rate", selection: $vm.serialBaud) {
                        ForEach(SerialProfileOptions.standardBaudRates, id: \.self) { b in
                            Text("\(b)").tag(b)
                        }
                    }
                    Picker("Data Bits", selection: $vm.serialDataBits) {
                        ForEach([5, 6, 7, 8], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Stop Bits", selection: $vm.serialStopBits) {
                        ForEach([1, 2], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Parity", selection: $vm.serialParity) {
                        ForEach(SerialParity.allCases, id: \.self) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                    Picker("Newline", selection: $vm.serialNewline) {
                        ForEach(SerialNewlineMode.allCases, id: \.self) { n in
                            Text(n.rawValue).tag(n)
                        }
                    }
                    Toggle("Local Echo", isOn: $vm.serialLocalEcho)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save Profile") {
                    onSave(vm.buildProfile())
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 520)
    }
}
