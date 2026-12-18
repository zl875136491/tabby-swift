import Foundation
import TabbyCore

public struct SFTPFileEntry: Identifiable, Equatable, Sendable {
    public var id: String { fullPath }
    public let name: String
    public let fullPath: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let permissions: String
    public let size: Int64
    public let modified: String

    public init(
        name: String,
        fullPath: String,
        isDirectory: Bool,
        isSymlink: Bool,
        permissions: String,
        size: Int64,
        modified: String
    ) {
        self.name = name
        self.fullPath = fullPath
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.permissions = permissions
        self.size = size
        self.modified = modified
    }

    public var formattedSize: String {
        if isDirectory { return "--" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

public final class SFTPClient: @unchecked Sendable {
    public let options: SSHProfileOptions
    private let password: String?

    public init(options: SSHProfileOptions, password: String? = nil) {
        self.options = options
        self.password = password
    }

    public func listDirectory(path: String) async throws -> [SFTPFileEntry] {
        let escaped = escapeSFTPArg(path)
        let output = try await runSFTPBatch("ls -la \(escaped)\n")
        return parseListing(output, basePath: path)
    }

    public func download(remotePath: String, to localURL: URL) async throws {
        let cmd = "get -r \(escapeSFTPArg(remotePath)) \(escapeSFTPArg(localURL.path))\n"
        _ = try await runSFTPBatch(cmd)
    }

    public func upload(localURL: URL, toRemoteDir remoteDir: String) async throws {
        let target = remoteDir.hasSuffix("/") ? "\(remoteDir)\(localURL.lastPathComponent)" : "\(remoteDir)/\(localURL.lastPathComponent)"
        let cmd = "put -r \(escapeSFTPArg(localURL.path)) \(escapeSFTPArg(target))\n"
        _ = try await runSFTPBatch(cmd)
    }

    public func makeDirectory(path: String) async throws {
        _ = try await runSFTPBatch("mkdir \(escapeSFTPArg(path))\n")
    }

    public func remove(path: String, isDirectory: Bool) async throws {
        let verb = isDirectory ? "rmdir" : "rm"
        _ = try await runSFTPBatch("\(verb) \(escapeSFTPArg(path))\n")
    }

    public func rename(from oldPath: String, to newPath: String) async throws {
        _ = try await runSFTPBatch("rename \(escapeSFTPArg(oldPath)) \(escapeSFTPArg(newPath))\n")
    }

    private func runSFTPBatch(_ commands: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/sftp")

                var args: [String] = ["-b", "-", "-o", "BatchMode=no"]
                if self.options.port != 22 {
                    args.append(contentsOf: ["-P", "\(self.options.port)"])
                }
                if !self.options.jumpHost.isEmpty {
                    args.append(contentsOf: ["-J", self.options.jumpHost])
                }
                for key in self.options.privateKeyPaths where !key.isEmpty {
                    args.append(contentsOf: ["-i", (key as NSString).expandingTildeInPath])
                }
                if let alias = self.options.sshConfigHostAlias, !alias.isEmpty {
                    args.append(alias)
                } else {
                    let prefix = self.options.user.isEmpty ? "" : "\(self.options.user)@"
                    args.append("\(prefix)\(self.options.host)")
                }
                proc.arguments = args

                var askpassURL: URL?
                var env = ProcessInfo.processInfo.environment
                if let pwd = self.password, !pwd.isEmpty {
                    let url = FileManager.default.temporaryDirectory
                        .appendingPathComponent("tabbyswift-sftp-askpass-\(UUID().uuidString).sh")
                    let escaped = pwd.replacingOccurrences(of: "'", with: "'\\''")
                    try? "#!/bin/sh\nprintf '%s\\n' '\(escaped)'\n".write(to: url, atomically: true, encoding: .utf8)
                    chmod(url.path, 0o700)
                    askpassURL = url
                    env["SSH_ASKPASS"] = url.path
                    env["SSH_ASKPASS_REQUIRE"] = "force"
                    env["DISPLAY"] = ":0"
                }
                proc.environment = env

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardInput = stdinPipe
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe

                defer {
                    if let url = askpassURL {
                        try? FileManager.default.removeItem(at: url)
                    }
                }

                do {
                    try proc.run()
                    if let cmdData = commands.data(using: .utf8) {
                        stdinPipe.fileHandleForWriting.write(cmdData)
                    }
                    stdinPipe.fileHandleForWriting.closeFile()
                    proc.waitUntilExit()

                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""

                    if proc.terminationStatus == 0 {
                        continuation.resume(returning: outStr)
                    } else {
                        let msg = errStr.trimmingCharacters(in: .whitespacesAndNewlines)
                        continuation.resume(throwing: NSError(
                            domain: "TabbySFTP",
                            code: Int(proc.terminationStatus),
                            userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "SFTP command failed (\(proc.terminationStatus))" : msg]
                        ))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func escapeSFTPArg(_ path: String) -> String {
        let escaped = path.replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func parseListing(_ output: String, basePath: String) -> [SFTPFileEntry] {
        var entries: [SFTPFileEntry] = []
        let normalizedBase = basePath.hasSuffix("/") ? basePath : "\(basePath)/"

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  !line.hasPrefix("sftp>"),
                  !line.hasPrefix("total ") else { continue }

            // Standard POSIX ls -la line: perms links owner group size month day time/year name
            let parts = line.split(maxSplits: 8, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 9 else { continue }

            let perms = String(parts[0])
            let size = Int64(parts[4]) ?? 0
            let modified = "\(parts[5]) \(parts[6]) \(parts[7])"
            let name = String(parts[8])

            if name == "." || name == ".." { continue }

            let isDir = perms.hasPrefix("d")
            let isLink = perms.hasPrefix("l")
            let cleanName = isLink ? (name.components(separatedBy: " -> ").first ?? name) : name
            let fullPath = basePath == "/" ? "/\(cleanName)" : "\(normalizedBase)\(cleanName)"

            entries.append(SFTPFileEntry(
                name: cleanName,
                fullPath: fullPath,
                isDirectory: isDir,
                isSymlink: isLink,
                permissions: perms,
                size: size,
                modified: modified
            ))
        }

        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
