import SwiftUI
import TabbyCore
import TabbyTerminal

@MainActor
private final class PortForwardUIState: ObservableObject {
    @Published var showingAddSheet = false
    @Published var selectedProfileID: String = ""
    @Published var forwardType: PortForwardType = .local
    @Published var bindAddress: String = "127.0.0.1"
    @Published var bindPort: Int = 8080
    @Published var targetAddress: String = "127.0.0.1"
    @Published var targetPort: Int = 80
}

struct PortForwardManagerView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject var manager: PortForwardManager = .shared
    @ObservedObject var l10n: LocalizationService = .shared
    let scheme: TerminalColorScheme
    var compact: Bool = false
    var filterProfileID: String? = nil
    var onClose: (() -> Void)? = nil

    @StateObject private var ui = PortForwardUIState()

    private var sshProfiles: [Profile] {
        var list = configService.config.profiles.filter { $0.type == .ssh }
        if configService.config.ssh.importOpenSSHConfig {
            list.append(contentsOf: SSHConfigParser.parseDefaultConfig())
        }
        return list
    }

    private var displayedForwards: [ManagedPortForward] {
        if let pid = filterProfileID {
            return manager.forwards.filter { $0.profileID == pid }
        }
        return manager.forwards
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider().background(scheme.borderSubtle)

            if displayedForwards.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "arrow.left.arrow.right.circle")
                        .font(.system(size: compact ? 26 : 36))
                        .foregroundColor(.secondary)
                    Text(l10n.t("forwards.empty"))
                        .font(.system(size: compact ? 12 : 13))
                        .foregroundColor(.secondary)
                    Button(action: openAddSheet) {
                        Label(l10n.t("forwards.add"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(compact ? .small : .regular)
                    .disabled(sshProfiles.isEmpty)
                    if sshProfiles.isEmpty {
                        Text(l10n.t("forwards.no_ssh_hosts"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(displayedForwards) { item in
                            tunnelCard(item)
                        }
                    }
                    .padding(compact ? 8 : 14)
                }
            }
        }
        .sheet(isPresented: $ui.showingAddSheet) {
            addForwardSheet
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            if !compact {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("forwards.title")).font(.title2.bold())
                    Text(l10n.t("forwards.subtitle")).font(.caption).foregroundColor(.secondary)
                }
            } else {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .foregroundColor(scheme.accentColor)
                Text(l10n.t("sidebar.forwards"))
                    .font(.system(size: 12, weight: .semibold))
                if manager.activeCount > 0 {
                    Text("\(manager.activeCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.22), in: Capsule())
                        .foregroundColor(.green)
                }
            }

            Spacer()

            if manager.activeCount > 0 {
                Button(l10n.t("forwards.stop_all")) {
                    manager.stopAll()
                }
                .controlSize(.small)
            }

            Button(action: openAddSheet) {
                Label(l10n.t("forwards.add"), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(sshProfiles.isEmpty)

            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, compact ? 10 : 0)
        .padding(.vertical, compact ? 8 : 4)
    }

    private func tunnelCard(_ item: ManagedPortForward) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor(item.status))
                    .frame(width: 8, height: 8)

                Text(typeBadge(item.config.type))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(typeColor(item.config.type).opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundColor(typeColor(item.config.type))

                Text(item.profileName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)

                Spacer()

                Text(statusLabel(item.status))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(statusColor(item.status))
            }

            // Visual Route Diagram
            HStack(spacing: 6) {
                Image(systemName: "network")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Text(item.summaryRoute)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if let pid = item.pid {
                    Text("PID \(pid)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            if case .failed(let err) = item.status {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundColor(.red)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                if item.status.isRunning {
                    Button(action: { manager.stop(id: item.id) }) {
                        Label(l10n.t("forwards.stop"), systemImage: "stop.fill")
                    }
                    .controlSize(.mini)

                    Button(action: { manager.restart(id: item.id) }) {
                        Label(l10n.t("forwards.restart"), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.mini)
                } else {
                    Button(action: { manager.start(id: item.id) }) {
                        Label(l10n.t("forwards.start"), systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }

                Spacer()

                Button(role: .destructive, action: { manager.remove(id: item.id) }) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(item.status == .active ? Color.green.opacity(0.45) : scheme.borderSubtle, lineWidth: 1)
        )
    }

    private var addForwardSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("forwards.add")).font(.title3.bold())

            Form {
                Picker(l10n.t("forwards.host"), selection: $ui.selectedProfileID) {
                    ForEach(sshProfiles) { p in
                        Text("\(p.name) (\(p.subtitle))").tag(p.id)
                    }
                }

                Picker(l10n.t("forwards.type"), selection: $ui.forwardType) {
                    Text(l10n.t("forwards.type.local")).tag(PortForwardType.local)
                    Text(l10n.t("forwards.type.remote")).tag(PortForwardType.remote)
                    Text(l10n.t("forwards.type.dynamic")).tag(PortForwardType.dynamic)
                }

                TextField(l10n.t("forwards.bind_addr"), text: $ui.bindAddress)
                TextField(l10n.t("forwards.bind_port"), value: $ui.bindPort, format: .number)

                if ui.forwardType != .dynamic {
                    TextField(l10n.t("forwards.target_addr"), text: $ui.targetAddress)
                    TextField(l10n.t("forwards.target_port"), value: $ui.targetPort, format: .number)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button(l10n.t("action.cancel")) { ui.showingAddSheet = false }
                Button(l10n.t("forwards.start")) {
                    if let profile = sshProfiles.first(where: { $0.id == ui.selectedProfileID }) ?? sshProfiles.first {
                        let cfg = PortForwardConfig(
                            type: ui.forwardType,
                            bindAddress: ui.bindAddress,
                            bindPort: ui.bindPort,
                            targetAddress: ui.targetAddress,
                            targetPort: ui.targetPort
                        )
                        manager.addForward(profile: profile, config: cfg, autoStart: true)
                    }
                    ui.showingAddSheet = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440, height: 340)
    }

    private func openAddSheet() {
        if let filterProfileID {
            ui.selectedProfileID = filterProfileID
        } else if ui.selectedProfileID.isEmpty, let first = sshProfiles.first {
            ui.selectedProfileID = first.id
        }
        ui.showingAddSheet = true
    }

    private func statusColor(_ status: PortForwardStatus) -> Color {
        switch status {
        case .active: return .green
        case .connecting: return .orange
        case .stopped: return .gray
        case .failed: return .red
        }
    }

    private func statusLabel(_ status: PortForwardStatus) -> String {
        switch status {
        case .active: return l10n.t("forwards.status.active")
        case .connecting: return l10n.t("forwards.status.connecting")
        case .stopped: return l10n.t("forwards.status.stopped")
        case .failed: return l10n.t("forwards.status.failed")
        }
    }

    private func typeBadge(_ type: PortForwardType) -> String {
        switch type {
        case .local: return "-L"
        case .remote: return "-R"
        case .dynamic: return "-D"
        }
    }

    private func typeColor(_ type: PortForwardType) -> Color {
        switch type {
        case .local: return .blue
        case .remote: return .purple
        case .dynamic: return .teal
        }
    }
}
