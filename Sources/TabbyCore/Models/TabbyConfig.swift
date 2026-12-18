import Foundation

public enum TabLocation: String, Codable, CaseIterable, Sendable {
    case top
    case bottom
    case left
    case right

    public var displayName: String {
        rawValue.capitalized
    }
}

public enum CursorShape: String, Codable, CaseIterable, Sendable {
    case block
    case beam
    case underline

    public var displayName: String {
        switch self {
        case .block: return "Block"
        case .beam: return "Beam (Bar)"
        case .underline: return "Underline"
        }
    }
}

public enum BellMode: String, Codable, CaseIterable, Sendable {
    case off
    case visual
    case audible

    public var displayName: String {
        rawValue.capitalized
    }
}

public enum DockPosition: String, Codable, CaseIterable, Sendable {
    case off
    case top
    case bottom
    case left
    case right

    public var displayName: String {
        rawValue.capitalized
    }
}

public enum OptionAsMetaMode: String, Codable, CaseIterable, Sendable {
    case none
    case left
    case right
    case both

    public var displayName: String {
        switch self {
        case .none: return "Disabled (macOS special chars)"
        case .left: return "Left Option as Meta"
        case .right: return "Right Option as Meta"
        case .both: return "Both Option keys as Meta"
        }
    }
}

public struct AppearanceConfig: Codable, Equatable, Sendable {
    public var colorSchemeName: String
    public var lightColorSchemeName: String
    public var followSystemAppearance: Bool
    public var tabsLocation: TabLocation
    public var flexTabs: Bool
    public var opacity: Double
    public var vibrancy: Bool
    public var dock: DockPosition
    public var dockFill: Double
    public var dockHideOnBlur: Bool
    public var lastTabClosesWindow: Bool
    public var spaciness: Double
    public var animations: Bool
    public var showSidebar: Bool
    public var sidebarWidth: Double

    public init(
        colorSchemeName: String = "Tabby Default",
        lightColorSchemeName: String = "Tabby Default Light",
        followSystemAppearance: Bool = false,
        tabsLocation: TabLocation = .top,
        flexTabs: Bool = false,
        opacity: Double = 1.0,
        vibrancy: Bool = false,
        dock: DockPosition = .off,
        dockFill: Double = 0.5,
        dockHideOnBlur: Bool = false,
        lastTabClosesWindow: Bool = false,
        spaciness: Double = 1.0,
        animations: Bool = true,
        showSidebar: Bool = true,
        sidebarWidth: Double = 265
    ) {
        self.colorSchemeName = colorSchemeName
        self.lightColorSchemeName = lightColorSchemeName
        self.followSystemAppearance = followSystemAppearance
        self.tabsLocation = tabsLocation
        self.flexTabs = flexTabs
        self.opacity = opacity
        self.vibrancy = vibrancy
        self.dock = dock
        self.dockFill = dockFill
        self.dockHideOnBlur = dockHideOnBlur
        self.lastTabClosesWindow = lastTabClosesWindow
        self.spaciness = spaciness
        self.animations = animations
        self.showSidebar = showSidebar
        self.sidebarWidth = sidebarWidth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colorSchemeName = try c.decodeIfPresent(String.self, forKey: .colorSchemeName) ?? "Tabby Default"
        lightColorSchemeName = try c.decodeIfPresent(String.self, forKey: .lightColorSchemeName) ?? "Tabby Default Light"
        followSystemAppearance = try c.decodeIfPresent(Bool.self, forKey: .followSystemAppearance) ?? false
        tabsLocation = try c.decodeIfPresent(TabLocation.self, forKey: .tabsLocation) ?? .top
        flexTabs = try c.decodeIfPresent(Bool.self, forKey: .flexTabs) ?? false
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
        vibrancy = try c.decodeIfPresent(Bool.self, forKey: .vibrancy) ?? false
        dock = try c.decodeIfPresent(DockPosition.self, forKey: .dock) ?? .off
        dockFill = try c.decodeIfPresent(Double.self, forKey: .dockFill) ?? 0.5
        dockHideOnBlur = try c.decodeIfPresent(Bool.self, forKey: .dockHideOnBlur) ?? false
        lastTabClosesWindow = try c.decodeIfPresent(Bool.self, forKey: .lastTabClosesWindow) ?? false
        spaciness = try c.decodeIfPresent(Double.self, forKey: .spaciness) ?? 1.0
        animations = try c.decodeIfPresent(Bool.self, forKey: .animations) ?? true
        showSidebar = try c.decodeIfPresent(Bool.self, forKey: .showSidebar) ?? true
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 265
    }
}

public struct TerminalConfig: Codable, Equatable, Sendable {
    public var fontFamily: String
    public var fontSize: Double
    public var lineHeight: Double
    public var fontLigatures: Bool
    public var cursorShape: CursorShape
    public var cursorBlink: Bool
    public var scrollbackLines: Int
    public var bell: BellMode
    public var copyOnSelect: Bool
    public var pasteOnMiddleClick: Bool
    public var rightClickAction: String
    public var altIsMeta: OptionAsMetaMode
    public var wordSeparators: String
    public var showBuiltinProfiles: Bool
    public var showRecentProfiles: Int
    public var autoOpenSFTP: Bool
    public var warnOnMultilinePaste: Bool
    public var bracketedPaste: Bool
    public var linkifyEnabled: Bool
    public var autoSudoPassword: Bool
    public var focusFollowsMouse: Bool
    public var defaultProfileID: String?

    public init(
        fontFamily: String = "Menlo",
        fontSize: Double = 14,
        lineHeight: Double = 1.15,
        fontLigatures: Bool = true,
        cursorShape: CursorShape = .block,
        cursorBlink: Bool = true,
        scrollbackLines: Int = 25_000,
        bell: BellMode = .visual,
        copyOnSelect: Bool = false,
        pasteOnMiddleClick: Bool = true,
        rightClickAction: String = "menu",
        altIsMeta: OptionAsMetaMode = .left,
        wordSeparators: String = " ()[]{}'\"`,;:",
        showBuiltinProfiles: Bool = true,
        showRecentProfiles: Int = 5,
        autoOpenSFTP: Bool = false,
        warnOnMultilinePaste: Bool = true,
        bracketedPaste: Bool = true,
        linkifyEnabled: Bool = true,
        autoSudoPassword: Bool = false,
        focusFollowsMouse: Bool = false,
        defaultProfileID: String? = nil
    ) {
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.lineHeight = lineHeight
        self.fontLigatures = fontLigatures
        self.cursorShape = cursorShape
        self.cursorBlink = cursorBlink
        self.scrollbackLines = scrollbackLines
        self.bell = bell
        self.copyOnSelect = copyOnSelect
        self.pasteOnMiddleClick = pasteOnMiddleClick
        self.rightClickAction = rightClickAction
        self.altIsMeta = altIsMeta
        self.wordSeparators = wordSeparators
        self.showBuiltinProfiles = showBuiltinProfiles
        self.showRecentProfiles = showRecentProfiles
        self.autoOpenSFTP = autoOpenSFTP
        self.warnOnMultilinePaste = warnOnMultilinePaste
        self.bracketedPaste = bracketedPaste
        self.linkifyEnabled = linkifyEnabled
        self.autoSudoPassword = autoSudoPassword
        self.focusFollowsMouse = focusFollowsMouse
        self.defaultProfileID = defaultProfileID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontFamily = try c.decodeIfPresent(String.self, forKey: .fontFamily) ?? "Menlo"
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 14
        lineHeight = try c.decodeIfPresent(Double.self, forKey: .lineHeight) ?? 1.15
        fontLigatures = try c.decodeIfPresent(Bool.self, forKey: .fontLigatures) ?? true
        cursorShape = try c.decodeIfPresent(CursorShape.self, forKey: .cursorShape) ?? .block
        cursorBlink = try c.decodeIfPresent(Bool.self, forKey: .cursorBlink) ?? true
        scrollbackLines = try c.decodeIfPresent(Int.self, forKey: .scrollbackLines) ?? 25_000
        bell = try c.decodeIfPresent(BellMode.self, forKey: .bell) ?? .visual
        copyOnSelect = try c.decodeIfPresent(Bool.self, forKey: .copyOnSelect) ?? false
        pasteOnMiddleClick = try c.decodeIfPresent(Bool.self, forKey: .pasteOnMiddleClick) ?? true
        rightClickAction = try c.decodeIfPresent(String.self, forKey: .rightClickAction) ?? "menu"
        altIsMeta = try c.decodeIfPresent(OptionAsMetaMode.self, forKey: .altIsMeta) ?? .left
        wordSeparators = try c.decodeIfPresent(String.self, forKey: .wordSeparators) ?? " ()[]{}'\"`,;:"
        showBuiltinProfiles = try c.decodeIfPresent(Bool.self, forKey: .showBuiltinProfiles) ?? true
        showRecentProfiles = try c.decodeIfPresent(Int.self, forKey: .showRecentProfiles) ?? 5
        autoOpenSFTP = try c.decodeIfPresent(Bool.self, forKey: .autoOpenSFTP) ?? false
        warnOnMultilinePaste = try c.decodeIfPresent(Bool.self, forKey: .warnOnMultilinePaste) ?? true
        bracketedPaste = try c.decodeIfPresent(Bool.self, forKey: .bracketedPaste) ?? true
        linkifyEnabled = try c.decodeIfPresent(Bool.self, forKey: .linkifyEnabled) ?? true
        autoSudoPassword = try c.decodeIfPresent(Bool.self, forKey: .autoSudoPassword) ?? false
        focusFollowsMouse = try c.decodeIfPresent(Bool.self, forKey: .focusFollowsMouse) ?? false
        defaultProfileID = try c.decodeIfPresent(String.self, forKey: .defaultProfileID)
    }
}

public struct SSHGlobalConfig: Codable, Equatable, Sendable {
    public var importOpenSSHConfig: Bool
    public var warnOnClose: Bool
    public var verifyHostKeys: Bool
    public var defaultKeepaliveInterval: Int

    public init(
        importOpenSSHConfig: Bool = true,
        warnOnClose: Bool = false,
        verifyHostKeys: Bool = true,
        defaultKeepaliveInterval: Int = 30
    ) {
        self.importOpenSSHConfig = importOpenSSHConfig
        self.warnOnClose = warnOnClose
        self.verifyHostKeys = verifyHostKeys
        self.defaultKeepaliveInterval = defaultKeepaliveInterval
    }
}

public struct TabbyConfig: Codable, Equatable, Sendable {
    public var version: Int
    public var language: AppLanguage
    public var appearance: AppearanceConfig
    public var terminal: TerminalConfig
    public var ssh: SSHGlobalConfig
    public var profiles: [Profile]
    public var groups: [ProfileGroup]
    public var recentProfileIDs: [String]
    public var hotkeys: [String: [String]]
    public var recoverTabs: Bool
    public var enableWelcomeTab: Bool
    public var hideTray: Bool
    public var vaultEnabled: Bool

    public init(
        version: Int = 1,
        language: AppLanguage = .zhHans,
        appearance: AppearanceConfig = AppearanceConfig(),
        terminal: TerminalConfig = TerminalConfig(),
        ssh: SSHGlobalConfig = SSHGlobalConfig(),
        profiles: [Profile] = [],
        groups: [ProfileGroup] = [],
        recentProfileIDs: [String] = [],
        hotkeys: [String: [String]] = HotkeyRegistry.defaultMacOSBindings,
        recoverTabs: Bool = true,
        enableWelcomeTab: Bool = false,
        hideTray: Bool = false,
        vaultEnabled: Bool = false
    ) {
        self.version = version
        self.language = language
        self.appearance = appearance
        self.terminal = terminal
        self.ssh = ssh
        self.profiles = profiles
        self.groups = groups
        self.recentProfileIDs = recentProfileIDs
        self.hotkeys = hotkeys
        self.recoverTabs = recoverTabs
        self.enableWelcomeTab = enableWelcomeTab
        self.hideTray = hideTray
        self.vaultEnabled = vaultEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhHans
        appearance = try c.decodeIfPresent(AppearanceConfig.self, forKey: .appearance) ?? AppearanceConfig()
        terminal = try c.decodeIfPresent(TerminalConfig.self, forKey: .terminal) ?? TerminalConfig()
        ssh = try c.decodeIfPresent(SSHGlobalConfig.self, forKey: .ssh) ?? SSHGlobalConfig()
        profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
        groups = try c.decodeIfPresent([ProfileGroup].self, forKey: .groups) ?? []
        recentProfileIDs = try c.decodeIfPresent([String].self, forKey: .recentProfileIDs) ?? []
        hotkeys = try c.decodeIfPresent([String: [String]].self, forKey: .hotkeys) ?? HotkeyRegistry.defaultMacOSBindings
        recoverTabs = try c.decodeIfPresent(Bool.self, forKey: .recoverTabs) ?? true
        enableWelcomeTab = try c.decodeIfPresent(Bool.self, forKey: .enableWelcomeTab) ?? false
        hideTray = try c.decodeIfPresent(Bool.self, forKey: .hideTray) ?? false
        vaultEnabled = try c.decodeIfPresent(Bool.self, forKey: .vaultEnabled) ?? false
    }
}
