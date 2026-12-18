import SwiftUI
import AppKit
import TabbyCore

@MainActor
private final class SSHKeyManagerUIState: ObservableObject {
    @Published var showingGenerateSheet = false
    @Published var keyName: String = "id_ed25519_custom"
    @Published var algorithm: SSHKeyAlgorithm = .ed25519
    @Published var comment: String = "\(NSUserName())@mac"
    @Published var passphrase: String = ""
    @Published var errorMessage: String? = nil
    @Published var viewingPubKey: SSHKeyItem? = nil
    @Published var deletingKey: SSHKeyItem? = nil
}

struct SSHKeyManagerView: View {
    @ObservedObject var keyManager: SSHKeyManager = .shared
    @ObservedObject var l10n: LocalizationService = .shared
    @ObservedObject var workspace: WorkspaceStore
    let scheme: TerminalColorScheme
    var compact: Bool = false

    @StateObject private var ui = SSHKeyManagerUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 14) {
            if !compact {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.t("keys.title")).font(.title2.bold())
                        Text(l10n.t("keys.subtitle"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    actionButtons
                }
            } else {
                HStack(spacing: 6) {
                    Button(action: { ui.showingGenerateSheet = true }) {
                        Label(l10n.t("keys.generate"), systemImage: "plus.circle.fill")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button(action: importKey) {
                        Label(l10n.t("keys.import"), systemImage: "square.and.arrow.down")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button(action: { keyManager.refresh() }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("action.refresh"))
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
            }

            if let err = ui.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundColor(.red)
                    .padding(.horizontal, compact ? 10 : 0)
            }

            if keyManager.isLoading {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Spacer()
                }
                .padding(.vertical, 20)
            } else if keyManager.keys.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "key.slash")
                        .font(.system(size: 26))
                        .foregroundColor(.secondary)
                    Text(l10n.t("keys.empty"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Button(l10n.t("keys.generate")) {
                        ui.showingGenerateSheet = true
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(keyManager.keys) { item in
                            keyRow(item)
                        }
                    }
                    .padding(.horizontal, compact ? 8 : 0)
                    .padding(.bottom, 10)
                }
            }
        }
        .sheet(isPresented: $ui.showingGenerateSheet) {
            generateKeySheet
        }
        .sheet(item: $ui.viewingPubKey) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("\(item.name).pub").font(.headline)
                TextEditor(text: .constant(item.publicKeyContent ?? ""))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 460, height: 140)
                HStack {
                    Spacer()
                    Button(l10n.t("keys.copy_pub")) {
                        copyPublicKey(item)
                    }
                    Button(l10n.t("action.close")) { ui.viewingPubKey = nil }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
        }
        .alert(l10n.t("action.delete"), isPresented: Binding(
            get: { ui.deletingKey != nil },
            set: { if !$0 { ui.deletingKey = nil } }
        )) {
            Button(l10n.t("action.cancel"), role: .cancel) { ui.deletingKey = nil }
            Button(l10n.t("action.delete"), role: .destructive) {
                if let target = ui.deletingKey {
                    do {
                        try keyManager.deleteKey(target)
                        workspace.showToast("\(l10n.t("action.delete")): \(target.name)")
                    } catch {
                        ui.errorMessage = error.localizedDescription
                    }
                    ui.deletingKey = nil
                }
            }
        } message: {
            Text(l10n.t("keys.delete_confirm"))
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            Button(action: { keyManager.refresh() }) {
                Image(systemName: "arrow.clockwise")
            }
            .help(l10n.t("action.refresh"))

            Button(l10n.t("keys.import")) {
                importKey()
            }

            Button(l10n.t("keys.generate")) {
                ui.showingGenerateSheet = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func keyRow(_ item: SSHKeyItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .font(.system(size: 12))
                    .foregroundColor(item.isLoadedInAgent ? .green : scheme.accentColor)

                Text(item.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)

                Text(item.keyType)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(scheme.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))

                if item.isLoadedInAgent {
                    Text(l10n.t("keys.in_agent"))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.green)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                }

                Spacer()
            }

            if !item.fingerprint.isEmpty {
                Text(item.fingerprint)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 6) {
                if item.publicKeyPath != nil {
                    Button(l10n.t("keys.copy_pub")) {
                        copyPublicKey(item)
                    }
                    .controlSize(.mini)

                    Button(l10n.t("keys.view_pub")) {
                        ui.viewingPubKey = item
                    }
                    .controlSize(.mini)
                }

                if !item.isLoadedInAgent {
                    Button(l10n.t("keys.add_agent")) {
                        addToAgent(item)
                    }
                    .controlSize(.mini)
                }

                Spacer()

                Button(role: .destructive) {
                    ui.deletingKey = item
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(9)
        .background(scheme.chromeBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(scheme.borderSubtle, lineWidth: 1)
        )
    }

    private var generateKeySheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("keys.gen_title")).font(.title3.bold())
            Form {
                TextField(l10n.t("keys.gen_name"), text: $ui.keyName)
                Picker(l10n.t("keys.gen_algo"), selection: $ui.algorithm) {
                    ForEach(SSHKeyAlgorithm.allCases) { algo in
                        Text(algo.displayName).tag(algo)
                    }
                }
                TextField(l10n.t("keys.gen_comment"), text: $ui.comment)
                SecureField(l10n.t("keys.gen_passphrase"), text: $ui.passphrase)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button(l10n.t("action.cancel")) { ui.showingGenerateSheet = false }
                Button(l10n.t("keys.generate")) {
                    Task {
                        do {
                            let created = try await keyManager.generateKey(
                                name: ui.keyName,
                                algorithm: ui.algorithm,
                                comment: ui.comment,
                                passphrase: ui.passphrase
                            )
                            await MainActor.run {
                                ui.showingGenerateSheet = false
                                ui.passphrase = ""
                                ui.errorMessage = nil
                                workspace.showToast("\(l10n.t("keys.gen_success")): \(created.name)")
                            }
                        } catch {
                            await MainActor.run {
                                ui.errorMessage = error.localizedDescription
                                ui.showingGenerateSheet = false
                            }
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 440, height: 300)
    }

    private func copyPublicKey(_ item: SSHKeyItem) {
        guard let pub = item.publicKeyContent else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pub, forType: .string)
        workspace.showToast(l10n.t("keys.copied_pub"))
    }

    private func addToAgent(_ item: SSHKeyItem) {
        Task {
            do {
                try await keyManager.addToAgent(item)
                await MainActor.run {
                    workspace.showToast("\(l10n.t("keys.added_agent")): \(item.name)")
                }
            } catch {
                await MainActor.run {
                    workspace.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func importKey() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let item = try keyManager.importPrivateKey(from: url)
            workspace.showToast("\(l10n.t("keys.import_success")): \(item.name)")
        } catch {
            ui.errorMessage = error.localizedDescription
        }
    }
}
