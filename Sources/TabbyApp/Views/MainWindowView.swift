import SwiftUI
import AppKit
import TabbyCore
import TabbyTerminal

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

@MainActor
private final class MainWindowMetrics: ObservableObject {
    @Published var size: CGSize = CGSize(width: 1280, height: 780)
}

struct MainWindowView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject var l10n: LocalizationService = .shared
    @StateObject private var windowMetrics = MainWindowMetrics()

    private var scheme: TerminalColorScheme {
        configService.activeColorScheme
    }

    private var splitVisibilityBinding: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: {
                configService.config.appearance.showSidebar ? .all : .detailOnly
            },
            set: { newValue in
                let shouldShow = (newValue != .detailOnly)
                if configService.config.appearance.showSidebar != shouldShow {
                    configService.config.appearance.showSidebar = shouldShow
                }
            }
        )
    }

    /// Only present root-level ProfileEditorSheet when no secondary sheet is open
    /// (ConnectionsPageView presents its own nested ProfileEditorSheet cleanly).
    private var rootEditingProfileBinding: Binding<Profile?> {
        Binding(
            get: {
                workspace.activeSecondaryPage == nil ? workspace.editingProfile : nil
            },
            set: { newValue in
                if workspace.activeSecondaryPage == nil {
                    workspace.editingProfile = newValue
                }
            }
        )
    }

    var body: some View {
        ZStack {
            // Primary Workspace: Standard macOS NavigationSplitView
            // Always visible underneath popup sheets!
            NavigationSplitView(columnVisibility: splitVisibilityBinding) {
                SidebarView(workspace: workspace, configService: configService)
                    .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 340)
            } detail: {
                activeTerminalBody
                    .background(scheme.backgroundRGB.swiftUIColor)
            }

            if workspace.isCommandPaletteOpen {
                CommandPaletteView(workspace: workspace, configService: configService)
                    .transition(.opacity)
                    .zIndex(20)
            }

            if workspace.isProfileSelectorOpen {
                ProfileSelectorView(workspace: workspace, configService: configService)
                    .transition(.opacity)
                    .zIndex(20)
            }

            if workspace.renamingTabID != nil {
                renameTabOverlay
                    .zIndex(30)
            }

            if !workspace.toasts.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    ForEach(workspace.toasts) { toast in
                        HStack(spacing: 8) {
                            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                .foregroundColor(toast.isError ? .red : scheme.accentColor)
                            Text(toast.text)
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(scheme.borderSubtle, lineWidth: 1)
                        )
                        .shadow(radius: 6)
                    }
                }
                .padding(.bottom, 20)
                .zIndex(40)
            }
        }
        .preferredColorScheme(scheme.isDark ? .dark : .light)
        .frame(minWidth: 860, minHeight: 520)
        .navigationTitle(workspace.activeSplitTab?.displayTitle ?? "TabbySwift")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: {
                    workspace.openConnectionsPage()
                }) {
                    Label(l10n.t("sidebar.connections"), systemImage: "plus")
                }
                .help(l10n.t("toolbar.profiles"))

                if workspace.activeTerminalController?.profile.type == .ssh {
                    Button(action: { workspace.toggleSFTPInActivePane() }) {
                        Label("SFTP", systemImage: "folder.badge.gearshape")
                    }
                    .help(l10n.t("toolbar.sftp"))

                    Button(action: { workspace.togglePortForwardsInActivePane() }) {
                        Label(l10n.t("sidebar.forwards"), systemImage: "arrow.left.arrow.right.circle")
                    }
                    .help(l10n.t("forwards.title"))
                }

                Button(action: { workspace.isCommandPaletteOpen.toggle() }) {
                    Label(l10n.t("toolbar.command_palette"), systemImage: "command")
                }
                .help(l10n.t("toolbar.command_palette"))

                Button(action: {
                    workspace.openSettingsTab()
                }) {
                    Label(l10n.t("toolbar.settings"), systemImage: "gearshape")
                }
                .help(l10n.t("toolbar.settings"))
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        if proxy.size.width > 100 && proxy.size.height > 100 {
                            windowMetrics.size = proxy.size
                        }
                    }
                    .onChange(of: proxy.size) { _, newSize in
                        if newSize.width > 100 && newSize.height > 100 {
                            windowMetrics.size = newSize
                        }
                    }
            }
        )
        // Popup Secondary Pages (macOS native modal sheets occupying 95% of main window)
        .sheet(item: $workspace.activeSecondaryPage) { page in
            let sheetW = max(800, floor(windowMetrics.size.width * 0.95))
            let sheetH = max(520, floor(windowMetrics.size.height * 0.95))
            Group {
                switch page {
                case .connections:
                    ConnectionsPageView(workspace: workspace, configService: configService)
                        .preferredColorScheme(scheme.isDark ? .dark : .light)
                case .settings:
                    SettingsView(configService: configService, workspace: workspace)
                        .preferredColorScheme(scheme.isDark ? .dark : .light)
                }
            }
            .frame(width: sheetW, height: sheetH)
        }
        .sheet(item: rootEditingProfileBinding) { profile in
            ProfileEditorSheet(profile: profile, isNew: workspace.isCreatingProfile) { saved in
                configService.saveProfile(saved)
                workspace.showToast("\(l10n.t("action.save")): \(saved.name)")
            }
        }
    }

    @ViewBuilder
    private var activeTerminalBody: some View {
        ZStack {
            ForEach(workspace.tabs) { tab in
                let isSelected = (workspace.activeTabID == tab.id)
                if case .terminal(let splitState) = tab {
                    SplitContainerView(
                        tabState: splitState,
                        workspace: workspace,
                        configService: configService
                    )
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .zIndex(isSelected ? 1 : 0)
                }
            }
        }
    }

    private var renameTabOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { workspace.renamingTabID = nil }

            VStack(alignment: .leading, spacing: 12) {
                Text(l10n.t("action.rename_tab"))
                    .font(.headline)
                TextField(l10n.t("tab.terminal"), text: $workspace.renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { workspace.commitRenameTab() }
                HStack {
                    Spacer()
                    Button(l10n.t("action.cancel")) { workspace.renamingTabID = nil }
                    Button(l10n.t("action.save")) { workspace.commitRenameTab() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
            .frame(width: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .shadow(radius: 16)
        }
    }
}
