import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TabbyCore
import TabbyTerminal

@MainActor
private final class SFTPUIState: ObservableObject {
    @Published var currentPath: String = "."
    @Published var entries: [SFTPFileEntry] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String? = nil
    @Published var statusMessage: String? = nil
    @Published var showingNewFolderAlert = false
    @Published var newFolderName = ""
}

struct SFTPBrowserView: View {
    let sshOptions: SSHProfileOptions
    let scheme: TerminalColorScheme
    let onClose: () -> Void

    @ObservedObject private var i18n = LocalizationService.shared
    @StateObject private var ui = SFTPUIState()

    private var client: SFTPClient {
        let key = "\(sshOptions.user)@\(sshOptions.host):\(sshOptions.port)"
        let pwd = VaultService.shared.getSecret(type: "ssh:password", key: key)
            ?? KeychainService.getPassword(account: key)
        return SFTPClient(options: sshOptions, password: pwd)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .foregroundColor(scheme.accentColor)
                Text("SFTP — \(sshOptions.host)")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Button(action: { loadDirectory(ui.currentPath) }) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(i18n.t("action.refresh"))

                Button(action: onClose) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(scheme.chromeBackground)

            Divider().background(scheme.borderSubtle)

            HStack(spacing: 6) {
                Button(action: goUp) {
                    Image(systemName: "arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(i18n.t("sftp.parent"))

                TextField("/", text: $ui.currentPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .onSubmit { loadDirectory(ui.currentPath) }

                Button(action: uploadFiles) {
                    Image(systemName: "arrow.up.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(i18n.t("sftp.upload"))

                Button(action: { ui.showingNewFolderAlert = true }) {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(i18n.t("sftp.new_folder"))
            }
            .padding(8)

            if let errorMessage = ui.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundColor(.red)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }

            if ui.isLoading {
                Spacer()
                ProgressView(i18n.t("sftp.loading"))
                    .controlSize(.small)
                Spacer()
            } else {
                List(ui.entries) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.isDirectory ? "folder.fill" : (entry.isSymlink ? "link" : "doc.text"))
                            .foregroundColor(entry.isDirectory ? scheme.accentColor : .secondary)
                            .frame(width: 16)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                                .font(.system(size: 12, weight: entry.isDirectory ? .medium : .regular))
                                .lineLimit(1)
                            Text("\(entry.permissions)  •  \(entry.formattedSize)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        Spacer()

                        if !entry.isDirectory {
                            Button(action: { downloadEntry(entry) }) {
                                Image(systemName: "arrow.down.circle")
                                    .font(.system(size: 13))
                            }
                            .buttonStyle(.borderless)
                            .help(i18n.t("sftp.download"))
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if entry.isDirectory {
                            loadDirectory(entry.fullPath)
                        } else {
                            downloadEntry(entry)
                        }
                    }
                    .contextMenu {
                        if entry.isDirectory {
                            Button(i18n.t("action.open_sftp")) { loadDirectory(entry.fullPath) }
                        } else {
                            Button(i18n.t("sftp.download")) { downloadEntry(entry) }
                        }
                        Divider()
                        Button(i18n.t("action.delete"), role: .destructive) { deleteEntry(entry) }
                    }
                }
                .listStyle(.plain)
            }

            if let statusMessage = ui.statusMessage {
                Divider().background(scheme.borderSubtle)
                HStack {
                    Text(statusMessage)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
        }
        .background(scheme.backgroundRGB.swiftUIColor)
        .onAppear { loadDirectory(ui.currentPath) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDrop(providers: providers)
            return true
        }
        .alert(i18n.t("sftp.new_folder"), isPresented: $ui.showingNewFolderAlert) {
            TextField(i18n.t("sftp.folder_name"), text: $ui.newFolderName)
            Button(i18n.t("action.cancel"), role: .cancel) { ui.newFolderName = "" }
            Button(i18n.t("action.create")) {
                createFolder(name: ui.newFolderName)
                ui.newFolderName = ""
            }
        }
    }

    private func goUp() {
        if ui.currentPath == "/" || ui.currentPath == "." {
            loadDirectory("/")
            return
        }
        let parent = (ui.currentPath as NSString).deletingLastPathComponent
        loadDirectory(parent.isEmpty ? "/" : parent)
    }

    private func loadDirectory(_ path: String) {
        ui.currentPath = path
        ui.isLoading = true
        ui.errorMessage = nil
        Task {
            do {
                let items = try await client.listDirectory(path: path)
                await MainActor.run {
                    self.ui.entries = items
                    self.ui.isLoading = false
                    self.ui.statusMessage = "\(items.count) \(self.i18n.t("sftp.items"))"
                }
            } catch {
                await MainActor.run {
                    self.ui.errorMessage = error.localizedDescription
                    self.ui.isLoading = false
                }
            }
        }
    }

    private func downloadEntry(_ entry: SFTPFileEntry) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = entry.name
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        ui.statusMessage = "\(i18n.t("sftp.download")): \(entry.name)..."
        Task {
            do {
                try await client.download(remotePath: entry.fullPath, to: dest)
                await MainActor.run {
                    self.ui.statusMessage = "\(self.i18n.t("sftp.download")): \(entry.name) ✓"
                }
            } catch {
                await MainActor.run {
                    self.ui.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func uploadFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            uploadSingle(url: url)
        }
    }

    private func uploadSingle(url: URL) {
        ui.statusMessage = "\(i18n.t("sftp.upload")): \(url.lastPathComponent)..."
        let targetDir = ui.currentPath
        Task {
            do {
                try await client.upload(localURL: url, toRemoteDir: targetDir)
                await MainActor.run {
                    self.ui.statusMessage = "\(self.i18n.t("sftp.upload")): \(url.lastPathComponent) ✓"
                    self.loadDirectory(targetDir)
                }
            } catch {
                await MainActor.run {
                    self.ui.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func createFolder(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let target = ui.currentPath.hasSuffix("/") ? "\(ui.currentPath)\(trimmed)" : "\(ui.currentPath)/\(trimmed)"
        Task {
            do {
                try await client.makeDirectory(path: target)
                await MainActor.run {
                    self.loadDirectory(self.ui.currentPath)
                }
            } catch {
                await MainActor.run {
                    self.ui.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func deleteEntry(_ entry: SFTPFileEntry) {
        Task {
            do {
                try await client.remove(path: entry.fullPath, isDirectory: entry.isDirectory)
                await MainActor.run {
                    self.loadDirectory(self.ui.currentPath)
                }
            } catch {
                await MainActor.run {
                    self.ui.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    DispatchQueue.main.async {
                        self.uploadSingle(url: url)
                    }
                }
            }
        }
    }
}
