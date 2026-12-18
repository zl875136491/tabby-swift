import Foundation
import CryptoKit
import CommonCrypto

public struct VaultSecret: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var type: String // "ssh:password", "ssh:key-passphrase", "sudo:password", "generic"
    public var key: String  // e.g. "user@host:22" or "sudo"
    public var value: String
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        type: String,
        key: String,
        value: String,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.type = type
        self.key = key
        self.value = value
        self.updatedAt = updatedAt
    }
}

private struct EncryptedVaultFile: Codable {
    var version: Int
    var saltBase64: String
    var iterations: UInt32
    var sealedBase64: String
}

public enum VaultError: Error, LocalizedError {
    case locked
    case invalidPassphrase
    case encryptionFailed
    case corruptedFile

    public var errorDescription: String? {
        switch self {
        case .locked: return "Vault is locked. Unlock it with your passphrase first."
        case .invalidPassphrase: return "Incorrect vault passphrase."
        case .encryptionFailed: return "Failed to encrypt vault contents."
        case .corruptedFile: return "Vault file is corrupted."
        }
    }
}

@MainActor
public final class VaultService: ObservableObject {
    public static let shared = VaultService()

    @Published public private(set) var isEnabled: Bool = false
    @Published public private(set) var isUnlocked: Bool = false
    @Published public private(set) var secrets: [VaultSecret] = []

    private let vaultFileURL: URL
    private var derivedKey: SymmetricKey?
    private var currentSalt: Data?

    public init(vaultFileURL: URL? = nil) {
        if let custom = vaultFileURL {
            self.vaultFileURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.vaultFileURL = appSupport
                .appendingPathComponent("TabbySwift", isDirectory: true)
                .appendingPathComponent("vault.enc.json")
        }
        self.isEnabled = FileManager.default.fileExists(atPath: self.vaultFileURL.path)
    }

    public func enable(passphrase: String) throws {
        var saltBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes)
        let salt = Data(saltBytes)
        let key = try Self.deriveKey(passphrase: passphrase, salt: salt, iterations: 120_000)
        self.currentSalt = salt
        self.derivedKey = key
        self.secrets = []
        self.isEnabled = true
        self.isUnlocked = true
        try persist()
    }

    public func unlock(passphrase: String) throws {
        guard let data = try? Data(contentsOf: vaultFileURL),
              let envelope = try? JSONDecoder().decode(EncryptedVaultFile.self, from: data),
              let salt = Data(base64Encoded: envelope.saltBase64),
              let sealedBytes = Data(base64Encoded: envelope.sealedBase64) else {
            throw VaultError.corruptedFile
        }
        let key = try Self.deriveKey(passphrase: passphrase, salt: salt, iterations: envelope.iterations)
        do {
            let box = try AES.GCM.SealedBox(combined: sealedBytes)
            let plaintext = try AES.GCM.open(box, using: key)
            let decoded = try JSONDecoder().decode([VaultSecret].self, from: plaintext)
            self.currentSalt = salt
            self.derivedKey = key
            self.secrets = decoded
            self.isUnlocked = true
            self.isEnabled = true
        } catch {
            throw VaultError.invalidPassphrase
        }
    }

    public func lock() {
        derivedKey = nil
        secrets = []
        isUnlocked = false
    }

    public func disable() {
        lock()
        try? FileManager.default.removeItem(at: vaultFileURL)
        isEnabled = false
    }

    public func addOrUpdateSecret(type: String, key: String, value: String) throws {
        guard isUnlocked else { throw VaultError.locked }
        if let idx = secrets.firstIndex(where: { $0.type == type && $0.key == key }) {
            secrets[idx].value = value
            secrets[idx].updatedAt = Date()
        } else {
            secrets.append(VaultSecret(type: type, key: key, value: value))
        }
        try persist()
    }

    public func removeSecret(id: String) throws {
        guard isUnlocked else { throw VaultError.locked }
        secrets.removeAll { $0.id == id }
        try persist()
    }

    public func getSecret(type: String, key: String) -> String? {
        guard isUnlocked else { return nil }
        return secrets.first(where: { $0.type == type && $0.key == key })?.value
    }

    private func persist() throws {
        guard let key = derivedKey, let salt = currentSalt else {
            throw VaultError.locked
        }
        let plaintext = try JSONEncoder().encode(secrets)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw VaultError.encryptionFailed
        }
        let envelope = EncryptedVaultFile(
            version: 1,
            saltBase64: salt.base64EncodedString(),
            iterations: 120_000,
            sealedBase64: combined.base64EncodedString()
        )
        try FileManager.default.createDirectory(
            at: vaultFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoded = try JSONEncoder().encode(envelope)
        try encoded.write(to: vaultFileURL, options: .atomic)
    }

    private static func deriveKey(passphrase: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        let passwordData = Data(passphrase.utf8)
        var derivedBytes = [UInt8](repeating: 0, count: 32)
        let status = derivedBytes.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passwordData.count,
                        saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw VaultError.encryptionFailed
        }
        return SymmetricKey(data: Data(derivedBytes))
    }
}
