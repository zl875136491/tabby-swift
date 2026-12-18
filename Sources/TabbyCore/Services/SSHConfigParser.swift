import Foundation

public enum SSHConfigParser {
    public static func parseDefaultConfig() -> [Profile] {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh/config")
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return []
        }
        return parse(content: content)
    }

    public static func parse(content: String) -> [Profile] {
        var profiles: [Profile] = []
        var currentAliases: [String] = []
        var currentOptions = SSHProfileOptions()

        func flush() {
            for alias in currentAliases {
                if alias.contains("*") || alias.contains("?") || alias.hasPrefix("!") {
                    continue
                }
                var opts = currentOptions
                if opts.host.isEmpty {
                    opts.host = alias
                }
                opts.sshConfigHostAlias = alias
                let profile = Profile(
                    id: "ssh-config:\(alias)",
                    type: .ssh,
                    name: "\(alias) (.ssh/config)",
                    icon: "network",
                    isBuiltin: true,
                    disableDynamicTitle: true,
                    sshOptions: opts
                )
                profiles.append(profile)
            }
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let parts = splitKeyValue(trimmed)
            guard parts.count >= 2 else { continue }
            let key = parts[0].lowercased()
            let value = parts[1]

            if key == "host" {
                flush()
                currentAliases = value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                currentOptions = SSHProfileOptions()
            } else if !currentAliases.isEmpty {
                switch key {
                case "hostname":
                    currentOptions.host = value
                case "user":
                    currentOptions.user = value
                case "port":
                    if let p = Int(value) { currentOptions.port = p }
                case "identityfile":
                    let expanded = (value as NSString).expandingTildeInPath
                    currentOptions.privateKeyPaths.append(expanded)
                case "proxyjump":
                    currentOptions.jumpHost = value
                case "forwardagent":
                    currentOptions.agentForward = (value.lowercased() == "yes")
                case "forwardx11":
                    currentOptions.x11Forward = (value.lowercased() == "yes")
                case "serveraliveinterval":
                    if let interval = Int(value) { currentOptions.keepaliveInterval = interval }
                case "localforward":
                    if let pf = parseForward(value, type: .local) {
                        currentOptions.forwardedPorts.append(pf)
                    }
                case "remoteforward":
                    if let pf = parseForward(value, type: .remote) {
                        currentOptions.forwardedPorts.append(pf)
                    }
                case "dynamicforward":
                    if let port = Int(value.split(separator: ":").last ?? "") {
                        currentOptions.forwardedPorts.append(
                            PortForwardConfig(type: .dynamic, bindAddress: "127.0.0.1", bindPort: port, targetAddress: "", targetPort: 0)
                        )
                    }
                default:
                    break
                }
            }
        }
        flush()
        return profiles
    }

    private static func splitKeyValue(_ line: String) -> [String] {
        if let eqIdx = line.firstIndex(of: "="),
           let wsIdx = line.firstIndex(where: { $0.isWhitespace }) {
            if eqIdx < wsIdx {
                let k = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces)
                let v = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
                return [k, v]
            }
        }
        if let wsIdx = line.firstIndex(where: { $0.isWhitespace }) {
            let k = String(line[..<wsIdx])
            let v = String(line[wsIdx...]).trimmingCharacters(in: .whitespaces)
            return [k, v]
        }
        return [line]
    }

    private static func parseForward(_ value: String, type: PortForwardType) -> PortForwardConfig? {
        let tokens = value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count >= 2 else { return nil }
        let bindParts = tokens[0].split(separator: ":").map(String.init)
        let targetParts = tokens[1].split(separator: ":").map(String.init)
        guard let bindPort = Int(bindParts.last ?? ""),
              let targetPort = Int(targetParts.last ?? ""),
              targetParts.count >= 2 else { return nil }
        let bindHost = bindParts.count >= 2 ? bindParts[0] : "127.0.0.1"
        let targetHost = targetParts[0]
        return PortForwardConfig(
            type: type,
            bindAddress: bindHost,
            bindPort: bindPort,
            targetAddress: targetHost,
            targetPort: targetPort
        )
    }
}
