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

    private var tabsLocation: TabLocation {
        configService.config.appearance.tabsLocation
    }

    var body: some View {
        ZStack {
            if configService.config.appearance.vibrancy {
                VisualEffectBackground(
                    material: scheme.isDark ? .hudWindow : .underWindowBackground,
                    blendingMode: .behindWindow
                )
                .ignoresSafeArea()
            } else {
                scheme.chromeBackground
                    .ignoresSafeArea()
            }

            mainContentLayout

            if workspace.isCommandPaletteOpen {
                CommandPaletteView(workspace: workspace, configService: configService)
                    .transition(.opacity)
            }

            if workspace.isProfileSelectorOpen {
                ProfileSelectorView(workspace: workspace, configService: configService)
                    .transition(.opacity)
            }

            if workspace.renamingTabID != nil {
                renameTabOverlay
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
            }
        }
        .preferredColorScheme(scheme.isDark ? .dark : .light)
        .frame(minWidth: 780, minHeight: 460)
        .sheet(item: $workspace.editingProfile) { profile in
            ProfileEditorSheet(profile: profile, isNew: workspace.isCreatingProfile) { saved in
                configService.saveProfile(saved)
                workspace.showToast("\(l10n.t("action.save")): \(saved.name)")
            }
        }
    }

    @ViewBuilder
    private var mainContentLayout: some View {
        switch tabsLocation {
        case .top:
            VStack(spacing: 0) {
                horizontalTabBar(isTop: true)
                Divider().background(scheme.borderSubtle)
                workspaceWithSidebar
            }
        case .bottom:
            VStack(spacing: 0) {
                workspaceWithSidebar
                Divider().background(scheme.borderSubtle)
                horizontalTabBar(isTop: false)
            }
        case .left:
            HStack(spacing: 0) {
                verticalTabBar
                Divider().background(scheme.borderSubtle)
                workspaceWithSidebar
            }
        case .right:
            HStack(spacing: 0) {
                workspaceWithSidebar
                Divider().background(scheme.borderSubtle)
                verticalTabBar
            }
        }
    }

    /// Persistent collapsible Left Sidebar (Connections / Active Sessions / SSH Keys) + Active Terminal/Settings Area
    private var workspaceWithSidebar: some View {
        HStack(spacing: 0) {
            if configService.config.appearance.showSidebar {
                SidebarView(workspace: workspace, configService: configService)
                    .frame(width: max(210, min(420, CGFloat(configService.config.appearance.sidebarWidth))))

                // Draggable resize handle
                Rectangle()
                    .fill(scheme.borderSubtle)
                    .frame(width: 4)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering { NSCursor.resizeLeftRight.push() }
                        else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let updated = configService.config.appearance.sidebarWidth + Double(value.translation.width)
                                configService.config.appearance.sidebarWidth = max(210, min(420, updated))
                            }
                    )
            }

            activeTabBody
        }
    }

    private func horizontalTabBar(isTop: Bool) -> some View {
        HStack(spacing: 0) {
            if isTop {
                Spacer().frame(width: 74)
            }

            // Sidebar Toggle Button
            toolbarIconButton(
                symbol: "sidebar.left",
                help: l10n.t("sidebar.toggle"),
                isHighlighted: configService.config.appearance.showSidebar
            ) {
                workspace.toggleSidebar()
            }
            .padding(.trailing, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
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
                .padding(.horizontal, 4)
            }

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                toolbarIconButton(symbol: "plus", help: l10n.t("toolbar.new_tab")) {
                    workspace.openNewTab()
                }
                toolbarIconButton(symbol: "rectangle.stack.person.crop", help: l10n.t("toolbar.profiles")) {
                    workspace.isProfileSelectorOpen.toggle()
                }
                if workspace.activeTerminalController?.profile.type == .ssh {
                    toolbarIconButton(
                        symbol: "folder.badge.gearshape",
                        help: l10n.t("toolbar.sftp"),
                        isHighlighted: workspace.activeTerminalController?.isSFTPOpen == true
                    ) {
                        workspace.toggleSFTPInActivePane()
                    }
                }
                toolbarIconButton(symbol: "command", help: l10n.t("toolbar.command_palette")) {
                    workspace.isCommandPaletteOpen.toggle()
                }
                toolbarIconButton(symbol: "gearshape", help: l10n.t("toolbar.settings")) {
                    workspace.openSettingsTab()
                }
            }
            .padding(.trailing, 10)
        }
        .frame(height: 38)
        .background(scheme.chromeBackground.opacity(configService.config.appearance.vibrancy ? 0.55 : 1.0))
    }

    private var verticalTabBar: some View {
        VStack(spacing: 4) {
            Spacer().frame(height: 28)
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabItemPill(
                            tab: tab,
                            index: index,
                            isActive: workspace.activeTabID == tab.id,
                            scheme: scheme,
                            isVertical: true,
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
                .padding(.horizontal, 6)
            }
            Divider().background(scheme.borderSubtle)
            HStack(spacing: 8) {
                toolbarIconButton(symbol: "sidebar.left", help: l10n.t("sidebar.toggle"), isHighlighted: configService.config.appearance.showSidebar) {
                    workspace.toggleSidebar()
                }
                toolbarIconButton(symbol: "plus", help: l10n.t("toolbar.new_tab")) { workspace.openNewTab() }
                toolbarIconButton(symbol: "rectangle.stack.person.crop", help: l10n.t("toolbar.profiles")) { workspace.isProfileSelectorOpen.toggle() }
                toolbarIconButton(symbol: "gearshape", help: l10n.t("toolbar.settings")) { workspace.openSettingsTab() }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 200)
        .background(scheme.chromeBackground.opacity(configService.config.appearance.vibrancy ? 0.55 : 1.0))
    }

    private func toolbarIconButton(symbol: String, help: String, isHighlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isHighlighted ? scheme.accentColor : scheme.foregroundRGB.swiftUIColor.opacity(0.8))
                .frame(width: 28, height: 26)
                .background(isHighlighted ? scheme.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private var activeTabBody: some View {
        ZStack {
            ForEach(workspace.tabs) { tab in
                let isSelected = (workspace.activeTabID == tab.id)
                Group {
                    switch tab {
                    case .terminal(let splitState):
                        SplitContainerView(
                            tabState: splitState,
                            workspace: workspace,
                            configService: configService
                        )
                    case .settings:
                        SettingsView(configService: configService, workspace: workspace)
                    }
                }
                .opacity(isSelected ? 1 : 0)
                .allowsHitTesting(isSelected)
                .zIndex(isSelected ? 1 : 0)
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
    var isVertical: Bool = false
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
        .frame(width: isVertical ? nil : 185, height: 30)
        .frame(maxWidth: isVertical ? .infinity : 210)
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
