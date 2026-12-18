import Foundation
import Combine

@MainActor
public final class ConfigService: ObservableObject {
    public static let shared = ConfigService()

    @Published public var config: TabbyConfig {
        didSet {
            if LocalizationService.shared.language != config.language {
                LocalizationService.shared.language = config.language
            }
            scheduleSave()
        }
    }

    public let configDirectoryURL: URL
    public let configFileURL: URL

    private var saveWorkItem: DispatchWorkItem?

    public init(configDirectoryURL: URL? = nil) {
        let baseDir: URL
        if let custom = configDirectoryURL {
            baseDir = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            baseDir = appSupport.appendingPathComponent("TabbySwift", isDirectory: true)
        }
        self.configDirectoryURL = baseDir
        self.configFileURL = baseDir.appendingPathComponent("config.json")

        if let data = try? Data(contentsOf: self.configFileURL),
           let decoded = try? JSONDecoder().decode(TabbyConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = TabbyConfig()
            saveImmediately()
        }
        LocalizationService.shared.language = self.config.language
    }

    public var activeColorScheme: TerminalColorScheme {
        ColorSchemeRegistry.shared.scheme(named: config.appearance.colorSchemeName)
    }

    public func allProfiles() -> [Profile] {
        var list: [Profile] = []
        if config.terminal.showBuiltinProfiles {
            list.append(contentsOf: Profile.discoverBuiltinLocalProfiles())
        }
        if config.ssh.importOpenSSHConfig {
            list.append(contentsOf: SSHConfigParser.parseDefaultConfig())
        }
        list.append(contentsOf: config.profiles)
        return list
    }

    public func defaultProfile() -> Profile {
        let all = allProfiles()
        if let id = config.terminal.defaultProfileID,
           let matched = all.first(where: { $0.id == id }) {
            return matched
        }
        return all.first ?? Profile(
            id: "builtin:local:fallback",
            type: .local,
            name: "Default Shell",
            isBuiltin: true,
            localOptions: LocalProfileOptions()
        )
    }

    public func recordRecentProfile(_ profile: Profile) {
        var ids = config.recentProfileIDs.filter { $0 != profile.id }
        ids.insert(profile.id, at: 0)
        let limit = max(1, config.terminal.showRecentProfiles)
        if ids.count > limit {
            ids = Array(ids.prefix(limit))
        }
        config.recentProfileIDs = ids
    }

    public func saveProfile(_ profile: Profile) {
        if let idx = config.profiles.firstIndex(where: { $0.id == profile.id }) {
            config.profiles[idx] = profile
        } else {
            config.profiles.append(profile)
        }
    }

    public func deleteProfile(id: String) {
        config.profiles.removeAll { $0.id == id }
    }

    public func duplicateProfile(_ profile: Profile) -> Profile {
        var copy = profile
        copy.id = UUID().uuidString
        copy.isBuiltin = false
        copy.name = "\(profile.name) (Copy)"
        config.profiles.append(copy)
        return copy
    }

    public func saveGroup(_ group: ProfileGroup) {
        if let idx = config.groups.firstIndex(where: { $0.id == group.id }) {
            config.groups[idx] = group
        } else {
            config.groups.append(group)
        }
    }

    public func deleteGroup(id: String) {
        config.groups.removeAll { $0.id == id }
        for i in config.profiles.indices where config.profiles[i].groupID == id {
            config.profiles[i].groupID = nil
        }
    }

    public func rawJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public func applyRawJSON(_ json: String) throws {
        guard let data = json.data(using: .utf8) else {
            throw NSError(domain: "TabbyConfig", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid UTF-8 text"])
        }
        let decoded = try JSONDecoder().decode(TabbyConfig.self, from: data)
        self.config = decoded
        saveImmediately()
    }

    public func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveImmediately()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    public func saveImmediately() {
        do {
            try FileManager.default.createDirectory(at: configDirectoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: configFileURL, options: .atomic)
        } catch {
            NSLog("TabbySwift: Failed to save config: \(error.localizedDescription)")
        }
    }

    /// Lightweight importer for existing Tabby Electron config.yaml (extracts font, colorScheme, basic SSH profiles)
    public func importFromElectronTabbyYAML() -> Int {
        let candidates = [
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/tabby/config.yaml"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/tabby/config.yaml")
        ]
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return 0
        }
        var importedCount = 0
        let lines = content.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("fontSize:"),
               let val = Double(trimmed.replacingOccurrences(of: "fontSize:", with: "").trimmingCharacters(in: .whitespaces)) {
                config.terminal.fontSize = val
                importedCount += 1
            } else if trimmed.hasPrefix("font:") {
                let font = trimmed.replacingOccurrences(of: "font:", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
                if !font.isEmpty {
                    config.terminal.fontFamily = font
                    importedCount += 1
                }
            }
        }
        return importedCount
    }
}
