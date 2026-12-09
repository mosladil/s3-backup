import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum SecretKey: String, CaseIterable {
    case accessKeyID = "aws-access-key-id"
    case secretAccessKey = "aws-secret-access-key"
    case repositoryPassword = "restic-repository-password"
}

/// The S3 keys and the repository password, always stored and loaded together.
struct Secrets: Codable, Equatable {
    var accessKeyID = ""
    var secretAccessKey = ""
    var repositoryPassword = ""

    subscript(key: SecretKey) -> String {
        get {
            switch key {
            case .accessKeyID: accessKeyID
            case .secretAccessKey: secretAccessKey
            case .repositoryPassword: repositoryPassword
            }
        }
        set {
            switch key {
            case .accessKeyID: accessKeyID = newValue
            case .secretAccessKey: secretAccessKey = newValue
            case .repositoryPassword: repositoryPassword = newValue
            }
        }
    }

    var isEmpty: Bool { accessKeyID.isEmpty && secretAccessKey.isEmpty && repositoryPassword.isEmpty }
}

enum SecretStoreError: LocalizedError {
    case cancelled
    case damaged
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            "Your backup keys are locked. Unlock them with Touch ID to back up."
        case .damaged:
            "The saved keys can't be read on this Mac. Enter them again in Settings."
        case .keychain(let status):
            "Keychain error: \(SecCopyErrorMessageString(status, nil) as String? ?? "status \(status)")"
        }
    }
}

/// Keeps the secrets in a file encrypted to a Secure Enclave key that only Touch ID (or the
/// login password as a fallback) can use. The app unlocks it once per launch and keeps the
/// secrets in memory, so scheduled backups run without asking again.
///
/// Saving needs no Touch ID: it encrypts to the Secure Enclave key's public half.
/// Macs without a Secure Enclave keep using the login Keychain.
enum SecretStore {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: Secrets?

    /// True when the secrets are protected by the Secure Enclave and Touch ID.
    static var usesSecureEnclave: Bool { SecureEnclave.isAvailable }

    /// The secrets, if they are unlocked (or there are none yet). Never prompts.
    static var unlocked: Secrets? {
        lock.lock(); defer { lock.unlock() }
        if cache == nil, !usesSecureEnclave || !FileManager.default.fileExists(atPath: fileURL.path),
           !LegacyKeychain.hasItem {
            cache = Secrets()
        }
        return cache
    }

    static var isLocked: Bool { unlocked == nil }

    static func read(_ key: SecretKey) -> String? {
        guard let value = unlocked?[key], !value.isEmpty else { return nil }
        return value
    }

    /// Asks for Touch ID and decrypts the secrets. Blocks while the prompt is up, so call it off the main thread.
    @discardableResult
    static func unlock(reason: String) throws -> Secrets {
        if let secrets = unlocked { return secrets }
        lock.lock(); defer { lock.unlock() }
        if let cache { return cache }
        let secrets: Secrets
        if usesSecureEnclave {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                secrets = try openSealedFile(reason: reason)
            } else {
                // First launch after the move from the Keychain: seal the old item, then delete it.
                secrets = try LegacyKeychain.load()
                if !secrets.isEmpty { try writeSealedFile(secrets) }
                LegacyKeychain.delete()
            }
        } else {
            secrets = try LegacyKeychain.load()
        }
        cache = secrets
        return secrets
    }

    static func save(_ secrets: Secrets) throws {
        lock.lock(); defer { lock.unlock() }
        if secrets == cache { return }
        if usesSecureEnclave {
            if secrets.isEmpty {
                try? FileManager.default.removeItem(at: fileURL)
            } else {
                try writeSealedFile(secrets)
            }
        } else {
            try LegacyKeychain.save(secrets)
        }
        cache = secrets
    }

    // MARK: Sealed file

    /// The file holds the Secure Enclave key (as a blob only this Mac's Secure Enclave can use),
    /// a one-time public key, and the secrets encrypted with the secret both keys agree on.
    private struct SealedFile: Codable {
        var version = 1
        var enclaveKey: Data
        var ephemeralPublicKey: Data
        var ciphertext: Data
    }

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("S3Backup", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("credentials.sealed")
    }

    private static let info = Data("S3 Backup secrets v1".utf8)

    private static func symmetricKey(_ shared: SharedSecret, ephemeral: Data, enclave: Data) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral + enclave, sharedInfo: info, outputByteCount: 32)
    }

    private static func writeSealedFile(_ secrets: Secrets) throws {
        // Keep the existing Secure Enclave key; make one the first time.
        let enclaveKey: SecureEnclave.P256.KeyAgreement.PrivateKey
        if let data = try? Data(contentsOf: fileURL),
           let file = try? JSONDecoder().decode(SealedFile.self, from: data),
           let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: file.enclaveKey) {
            enclaveKey = key
        } else {
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], &error
            ) else { throw error!.takeRetainedValue() as Error }
            enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        }
        let enclavePublic = enclaveKey.publicKey.x963Representation
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let ephemeralPublic = ephemeral.publicKey.x963Representation
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: enclaveKey.publicKey)
        let box = try AES.GCM.seal(JSONEncoder().encode(secrets),
                                   using: symmetricKey(shared, ephemeral: ephemeralPublic, enclave: enclavePublic))
        let file = SealedFile(enclaveKey: enclaveKey.dataRepresentation, ephemeralPublicKey: ephemeralPublic,
                              ciphertext: box.combined!)
        try JSONEncoder().encode(file).write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func openSealedFile(reason: String) throws -> Secrets {
        guard let data = try? Data(contentsOf: fileURL),
              let file = try? JSONDecoder().decode(SealedFile.self, from: data) else { throw SecretStoreError.damaged }
        let context = LAContext()
        context.localizedReason = reason
        let enclaveKey: SecureEnclave.P256.KeyAgreement.PrivateKey
        let ephemeralPublic: P256.KeyAgreement.PublicKey
        do {
            enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(
                dataRepresentation: file.enclaveKey, authenticationContext: context)
            ephemeralPublic = try P256.KeyAgreement.PublicKey(x963Representation: file.ephemeralPublicKey)
        } catch {
            throw SecretStoreError.damaged
        }
        let shared: SharedSecret
        do {
            shared = try enclaveKey.sharedSecretFromKeyAgreement(with: ephemeralPublic)  // Touch ID prompt
        } catch {
            throw SecretStoreError.cancelled
        }
        do {
            let key = symmetricKey(shared, ephemeral: file.ephemeralPublicKey,
                                   enclave: enclaveKey.publicKey.x963Representation)
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: file.ciphertext), using: key)
            return try JSONDecoder().decode(Secrets.self, from: plain)
        } catch {
            throw SecretStoreError.damaged
        }
    }
}

/// The login Keychain item earlier versions used. Kept to move old secrets over,
/// and as the store on Macs without a Secure Enclave.
private enum LegacyKeychain {
    /// The app's bundle ID when these items were written; it is cz.osladil.S3Backup now.
    static let service = "com.osladil.S3Backup"
    static let account = "credentials"

    static var hasItem: Bool {
        var query = baseQuery(account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnAttributes as String] = true  // attributes only: no access prompt
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
            || SecretKey.allCases.contains { key in
                var q = baseQuery(key.rawValue)
                q[kSecReturnAttributes as String] = true
                return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
            }
    }

    static func load() throws -> Secrets {
        if let data = try readData(account) {
            guard let secrets = try? JSONDecoder().decode(Secrets.self, from: data) else { throw SecretStoreError.damaged }
            return secrets
        }
        // The oldest builds kept one item per secret.
        var secrets = Secrets()
        for key in SecretKey.allCases {
            if let data = try readData(key.rawValue), let value = String(data: data, encoding: .utf8) {
                secrets[key] = value
            }
        }
        return secrets
    }

    static func save(_ secrets: Secrets) throws {
        if secrets.isEmpty { delete(); return }
        let data = try JSONEncoder().encode(secrets)
        let status = SecItemUpdate(baseQuery(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = baseQuery(account)
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            query[kSecAttrLabel as String] = "S3 Backup credentials"
            let add = SecItemAdd(query as CFDictionary, nil)
            guard add == errSecSuccess else { throw SecretStoreError.keychain(add) }
        } else if status != errSecSuccess {
            throw SecretStoreError.keychain(status)
        }
    }

    static func delete() {
        SecItemDelete(baseQuery(account) as CFDictionary)
        for key in SecretKey.allCases { SecItemDelete(baseQuery(key.rawValue) as CFDictionary) }
    }

    private static func readData(_ account: String) throws -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess: return item as? Data
        case errSecItemNotFound: return nil
        case errSecUserCanceled, errSecAuthFailed: throw SecretStoreError.cancelled
        default: throw SecretStoreError.keychain(status)
        }
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
