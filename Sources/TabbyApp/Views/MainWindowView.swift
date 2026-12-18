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

struct MainWindowView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService
    @ObservedObject var l10n: LocalizationService = .shared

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

    var body: some View {
        ZStack {
            // Primary Workspace: Standard macOS NavigationSplitView
            NavigationSplitView(columnVisibility: splitVisibilityBinding) {
                SidebarView(workspace: workspace, configService: configService)
                    .navigationSplitViewColumnWidth(min: 235, ideal: 268, max: 380)
            } detail: {
                VStack(spacing: 0) {
                    horizontalTabBar
                    Divider().background(scheme.borderSubtle)
                    activeTerminalBody
                }
                .background(scheme.backgroundRGB.swiftUIColor)
            }
            .opacity(workspace.isSettingsPresented ? 0 : 1)
            .allowsHitTesting(!workspace.isSettingsPresented)

            // Secondary Page: Full Dedicated Settings Page (with Back button)
            if workspace.isSettingsPresented {
                SettingsView(configService: configService, workspace: workspace)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .zIndex(10)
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
        .animation(.easeInOut(duration: 0.18), value: workspace.isSettingsPresented)
        .preferredColorScheme(scheme.isDark ? .dark : .light)
        .frame(minWidth: 860, minHeight: 520)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: { workspace.openNewTab() }) {
                    Label(l10n.t("toolbar.new_tab"), systemImage: "plus")
                }
                .help(l10n.t("toolbar.new_tab"))

                Button(action: { workspace.isProfileSelectorOpen.toggle() }) {
                    Label(l10n.t("toolbar.profiles"), systemImage: "rectangle.stack.person.crop")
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
                    workspace.isSettingsPresented.toggle()
                }) {
                    Label(l10n.t("toolbar.settings"), systemImage: "gearshape")
                }
                .help(l10n.t("toolbar.settings"))
            }
        }
        .sheet(item: $workspace.editingProfile) { profile in
            ProfileEditorSheet(profile: profile, isNew: workspace.isCreatingProfile) { saved in
                configService.saveProfile(saved)
                workspace.showToast("\(l10n.t("action.save")): \(saved.name)")
            }
        }
    }

    private var horizontalTabBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabItemPill(
                            tab: tab,
                            index: index,
                            isActive: workspace.activeTabID == tab.id,
                            scheme: scheme,
                            onSelect: { workspace.activeTabID = tab.id },
                            onClose: { workspace.closeTab(id: tab.id) },
                            onRename: {
                                workspace.activeTabID = tab.id
                                workspace.beginRenameActiveTab()
                            },
                            onDuplicate: {
                                workspace.activeTabID = tab.id
                                workspace.duplicateActiveTab()
                            }
                        )
                    }
                }
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 4)

            Button(action: { workspace.openNewTab() }) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(scheme.foregroundRGB.swiftUIColor.opacity(0.75))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .help(l10n.t("toolbar.new_tab"))
            .padding(.trailing, 8)
        }
        .frame(height: 36)
        .background(scheme.chromeBackground)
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

@MainActor
private final class TabPillState: ObservableObject {
    @Published var isHovered = false
}

private struct TabItemPill: View {
    let tab: WorkspaceTabKind
    let index: Int
    let isActive: Bool
    let scheme: TerminalColorScheme
    let onSelect: () -> Void
    let onClose: () -> Void
    let onRename: () -> Void
    let onDuplicate: () -> Void

    @ObservedObject var l10n: LocalizationService = .shared
    @StateObject private var ui = TabPillState()

    private var title: String {
        switch tab {
        case .terminal(let state): return state.displayTitle
        case .settings: return l10n.t("tab.settings")
        }
    }

    private var icon: String {
        switch tab {
        case .terminal(let state): return state.displayIcon
        case .settings: return "gearshape.fill"
        }
    }

    private var tabColor: Color? {
        if case .terminal(let state) = tab, let hex = state.colorHex {
            return RGBColor(hex: hex).swiftUIColor
        }
        return nil
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(tabColor ?? (isActive ? scheme.accentColor : scheme.foregroundRGB.swiftUIColor.opacity(0.6)))

            Text(title)
                .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                .foregroundColor(scheme.foregroundRGB.swiftUIColor.opacity(isActive ? 1.0 : 0.72))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if ui.isHovered || isActive {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(scheme.foregroundRGB.swiftUIColor.opacity(0.65))
                        .frame(width: 16, height: 16)
                        .background(scheme.foregroundRGB.swiftUIColor.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 185, height: 28)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isActive ? scheme.tabActiveBackground : (ui.isHovered ? scheme.tabInactiveBackground.opacity(1.5) : Color.clear))
        )
        .overlay(alignment: .bottom) {
            if isActive {
                Rectangle()
                    .fill(tabColor ?? scheme.accentColor)
                    .frame(height: 2)
                    .padding(.horizontal, 8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { ui.isHovered = $0 }
        .contextMenu {
            Button(l10n.t("action.rename_tab"), action: onRename)
            Button(l10n.t("action.duplicate_tab"), action: onDuplicate)
            Divider()
            Button(l10n.t("action.close_tab"), action: onClose)
        }
    }
}
