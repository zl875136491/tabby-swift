import SwiftUI
import TabbyCore
import TabbyTerminal

@MainActor
private final class ProfileSelectorUIState: ObservableObject {
    @Published var query: String = ""
}

struct ProfileSelectorView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject private var i18n = LocalizationService.shared

    @StateObject private var ui = ProfileSelectorUIState()
    @FocusState private var isFocused: Bool

    private var allProfiles: [Profile] {
        var list = configService.allProfiles()
        for port in SerialSession.availablePorts() {
            let name = URL(fileURLWithPath: port).lastPathComponent
            list.append(Profile(
                id: "builtin:serial:\(port)",
                type: .serial,
                name: "Serial \(name)",
                icon: "cable.connector",
                isBuiltin: true,
                serialOptions: SerialProfileOptions(portPath: port, baudRate: 115200)
            ))
        }
        return list
    }

    private var filteredProfiles: [Profile] {
        let q = ui.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return allProfiles }
        return allProfiles.filter {
            $0.name.localizedCaseInsensitiveContains(q) ||
            $0.subtitle.localizedCaseInsensitiveContains(q) ||
            $0.type.displayName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { workspace.isProfileSelectorOpen = false }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField(i18n.t("selector.placeholder"), text: $ui.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($isFocused)
                        .onSubmit { handleSubmit() }

                    Button(action: { workspace.isProfileSelectorOpen = false }) {
                        Text("ESC")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if !ui.query.trimmingCharacters(in: .whitespaces).isEmpty {
                            HStack(spacing: 10) {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                    .foregroundColor(.green)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(i18n.t("selector.quick_connect")): \(ui.query)")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(i18n.t("selector.quick_connect_sub"))
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                workspace.isProfileSelectorOpen = false
                                workspace.quickConnect(ui.query)
                            }
                        }

                        ForEach(filteredProfiles) { profile in
                            HStack(spacing: 10) {
                                Image(systemName: profile.resolvedSymbol)
                                    .foregroundColor(configService.activeColorScheme.accentColor)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .font(.system(size: 13, weight: .medium))
                                    Text(profile.subtitle)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(profile.type.displayName)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                workspace.isProfileSelectorOpen = false
                                workspace.openNewTab(profile: profile)
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 380)
            }
            .frame(width: 580)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(configService.activeColorScheme.borderSubtle, lineWidth: 1)
            )
            .shadow(radius: 24)
            .padding(.top, 64)
        }
        .onAppear { isFocused = true }
        .onExitCommand { workspace.isProfileSelectorOpen = false }
    }

    private func handleSubmit() {
        let q = ui.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let first = filteredProfiles.first, !q.contains("@"), !q.contains(":"), !q.hasPrefix("ssh "), !q.hasPrefix("telnet ") {
            workspace.isProfileSelectorOpen = false
            workspace.openNewTab(profile: first)
        } else {
            workspace.isProfileSelectorOpen = false
            workspace.quickConnect(q)
        }
    }
}
