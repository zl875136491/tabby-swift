import Foundation
import Darwin

public enum SSHKeyAlgorithm: String, CaseIterable, Identifiable, Sendable {
    case ed25519 = "ed25519"
    case rsa4096 = "rsa"
    case ecdsa = "ecdsa"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ed25519: return "ED25519 (Recommended)"
        case .rsa4096: return "RSA 4096-bit"
        case .ecdsa: return "ECDSA 521-bit"
        }
    }
}

public struct SSHKeyItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { privateKeyPath }
    public let name: String
    public let privateKeyPath: String
    public let publicKeyPath: String?
    public let keyType: String
    public let bits: Int?
    public let fingerprint: String
    public let comment: String
    public let isLoadedInAgent: Bool

    public var publicKeyContent: String? {
        guard let pubPath = publicKeyPath else { return nil }
        return try? String(contentsOfFile: pubPath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
public final class SSHKeyManager: ObservableObject {
    public static let shared = SSHKeyManager()

    @Published public private(set) var keys: [SSHKeyItem] = []
    @Published public private(set) var isLoading: Bool = false

    public let sshDirectoryURL: URL

    public init(sshDirectoryURL: URL? = nil) {
        self.sshDirectoryURL = sshDirectoryURL
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh", isDirectory: true)
        refresh()
    }

    public func refresh() {
        isLoading = true
        let dir = sshDirectoryURL
        DispatchQueue.global(qos: .userInitiated).async {
            let loadedFingerprints = Self.fetchAgentFingerprints()
            let scanned = Self.scanDirectory(dir, agentFingerprints: loadedFingerprints)
            DispatchQueue.main.async {
                self.keys = scanned
                self.isLoading = false
            }
        }
    }

    public func generateKey(
        name: String,
        algorithm: SSHKeyAlgorithm,
        comment: String,
        passphrase: String
    ) async throws -> SSHKeyItem {
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
        guard !safeName.isEmpty else {
            throw NSError(domain: "SSHKeyManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Key filename cannot be empty"])
        }
        try FileManager.default.createDirectory(at: sshDirectoryURL, withIntermediateDirectories: true)
        chmod(sshDirectoryURL.path, 0o700)

        let targetURL = sshDirectoryURL.appendingPathComponent(safeName)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            throw NSError(domain: "SSHKeyManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Key file \(safeName) already exists"])
        }

        var args = ["-t", algorithm.rawValue, "-f", targetURL.path, "-N", passphrase]
        if algorithm == .rsa4096 {
            args.append(contentsOf: ["-b", "4096"])
        } else if algorithm == .ecdsa {
            args.append(contentsOf: ["-b", "521"])
        }
        if !comment.isEmpty {
            args.append(contentsOf: ["-C", comment])
        }

        let (code, _, stderr) = try await Self.runTool("/usr/bin/ssh-keygen", args: args)
        guard code == 0 else {
            throw NSError(domain: "SSHKeyManager", code: Int(code), userInfo: [NSLocalizedDescriptionKey: stderr.isEmpty ? "ssh-keygen failed" : stderr])
        }

        chmod(targetURL.path, 0o600)
        let agentFPs = Self.fetchAgentFingerprints()
        let item = Self.inspectKeyFile(targetURL, agentFingerprints: agentFPs)
            ?? SSHKeyItem(
                name: safeName,
                privateKeyPath: targetURL.path,
                publicKeyPath: targetURL.path + ".pub",
                keyType: algorithm.rawValue.uppercased(),
                bits: nil,
                fingerprint: "",
                comment: comment,
                isLoadedInAgent: false
            )
        refresh()
        return item
    }

    public func importPrivateKey(from sourceURL: URL) throws -> SSHKeyItem {
        try FileManager.default.createDirectory(at: sshDirectoryURL, withIntermediateDirectories: true)
        chmod(sshDirectoryURL.path, 0o700)

        let destURL = sshDirectoryURL.appendingPathComponent(sourceURL.lastPathComponent)
        if sourceURL.path != destURL.path {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
        }
        chmod(destURL.path, 0o600)

        // Generate .pub if missing and key has no passphrase
        let pubPath = destURL.path + ".pub"
        if !FileManager.default.fileExists(atPath: pubPath) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            proc.arguments = ["-y", "-P", "", "-f", destURL.path]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if !data.isEmpty {
                    try? data.write(to: URL(fileURLWithPath: pubPath))
                }
            }
        }

        refresh()
        let agentFPs = Self.fetchAgentFingerprints()
        return Self.inspectKeyFile(destURL, agentFingerprints: agentFPs)
            ?? SSHKeyItem(
                name: destURL.lastPathComponent,
                privateKeyPath: destURL.path,
                publicKeyPath: FileManager.default.fileExists(atPath: pubPath) ? pubPath : nil,
                keyType: "KEY",
                bits: nil,
                fingerprint: "",
                comment: "",
                isLoadedInAgent: false
            )
    }

    public func addToAgent(_ item: SSHKeyItem) async throws {
        let (code, _, stderr) = try await Self.runTool("/usr/bin/ssh-add", args: ["--apple-use-keychain", item.privateKeyPath])
        if code != 0 {
            let (code2, _, stderr2) = try await Self.runTool("/usr/bin/ssh-add", args: [item.privateKeyPath])
            guard code2 == 0 else {
                throw NSError(domain: "SSHKeyManager", code: Int(code2), userInfo: [NSLocalizedDescriptionKey: stderr2.isEmpty ? stderr : stderr2])
            }
        }
        refresh()
    }

    public func deleteKey(_ item: SSHKeyItem) throws {
        try FileManager.default.removeItem(atPath: item.privateKeyPath)
        if let pub = item.publicKeyPath, FileManager.default.fileExists(atPath: pub) {
            try? FileManager.default.removeItem(atPath: pub)
        }
        refresh()
    }

    // MARK: - Private Scanning Helpers

    private nonisolated static func scanDirectory(_ dir: URL, agentFingerprints: Set<String>) -> [SSHKeyItem] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let ignoredNames: Set<String> = [
            "config", "known_hosts", "known_hosts.old", "authorized_keys", "environment", "rc"
        ]

        var results: [SSHKeyItem] = []
        for url in files {
            let name = url.lastPathComponent
            if name.hasSuffix(".pub") || ignoredNames.contains(name) { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if let header = readFilePrefix(url, maxBytes: 128),
               header.contains("PRIVATE KEY") {
                if let item = inspectKeyFile(url, agentFingerprints: agentFingerprints) {
                    results.append(item)
                }
            }
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func inspectKeyFile(_ url: URL, agentFingerprints: Set<String>) -> SSHKeyItem? {
        let pubPath = url.path + ".pub"
        let hasPub = FileManager.default.fileExists(atPath: pubPath)
        let targetForFingerprint = hasPub ? pubPath : url.path

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        proc.arguments = ["-lf", targetForFingerprint]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        var bits: Int? = nil
        var fingerprint = ""
        var comment = ""
        var keyType = "SSH"

        do {
            try proc.run()
            proc.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            if proc.terminationStatus == 0,
               let line = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !line.isEmpty {
                // Format: 256 SHA256:xxxx comment (ED25519)
                let parts = line.split(separator: " ").map(String.init)
                if parts.count >= 2 {
                    bits = Int(parts[0])
                    fingerprint = parts[1]
                }
                if let open = line.lastIndex(of: "("), let close = line.lastIndex(of: ")"), open < close {
                    keyType = String(line[line.index(after: open)..<close])
                }
                if parts.count >= 4 {
                    comment = parts[2..<(parts.count - 1)].joined(separator: " ")
                }
            }
        } catch {}

        return SSHKeyItem(
            name: url.lastPathComponent,
            privateKeyPath: url.path,
            publicKeyPath: hasPub ? pubPath : nil,
            keyType: keyType,
            bits: bits,
            fingerprint: fingerprint,
            comment: comment,
            isLoadedInAgent: !fingerprint.isEmpty && agentFingerprints.contains(fingerprint)
        )
    }

    private nonisolated static func fetchAgentFingerprints() -> Set<String> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-add")
        proc.arguments = ["-l"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        var fps: Set<String> = []
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            if proc.terminationStatus == 0, let str = String(data: data, encoding: .utf8) {
                for line in str.components(separatedBy: .newlines) {
                    let parts = line.split(separator: " ")
                    if parts.count >= 2 {
                        fps.insert(String(parts[1]))
                    }
                }
            }
        } catch {}
        return fps
    }

    private nonisolated static func readFilePrefix(_ url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: maxBytes)
        return String(data: data, encoding: .utf8)
    }

    private nonisolated static func runTool(_ path: String, args: [String]) async throws -> (Int32, String, String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: path)
                proc.arguments = args
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, out, err))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
