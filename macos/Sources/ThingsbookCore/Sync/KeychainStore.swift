import CryptoKit
import Foundation
#if os(macOS)
import IOKit
#endif
import LocalAuthentication
import Security

/// Hardware-bound AES-256-GCM credential vault stored in `~/Library/Application Support/Thingsbook/`.
///
/// Why not `SecItemAdd` on `login.keychain-db`?
/// On ad-hoc signed macOS builds (`codesign --sign -`), macOS binds legacy Keychain item ACLs to the exact
/// binary CDHash of each build, causing `securityd` to prompt for the Login Keychain ("Anmeldung") password
/// once per stored token after every single app update. Storing secrets in an owner-only (`0600`) AES-256-GCM
/// vault keyed via `HKDF-SHA256(localMasterKey, IOPlatformUUID)` keeps tokens encrypted at rest with zero
/// Keychain password prompts across updates.
public enum KeychainStore {
    private static let legacyServiceName = "com.thingsbook.macos"
    private static let migrationDefaultsKey = "tb_vault_v2_migrated"
    private static let primaryAuthAccount = "firebase_auth_session_v1"

    private static let lock = NSLock()
    private static var cachedEntries: [String: String]?

    // MARK: - Public API

    public static func saveString(_ value: String, account: String) {
        lock.lock()
        defer { lock.unlock() }

        let hadVaultBefore = FileManager.default.fileExists(atPath: vaultFileURL().path)
        var entries = loadVaultLocked()
        entries[account] = value
        persistVaultLocked(entries)
        UserDefaults.standard.removeObject(forKey: "tb_kc_fallback_\(account)")
        if !hadVaultBefore {
            deleteLegacyKeychainItemSilently(account: account)
        }
    }

    public static func loadString(account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }

        let vaultExists = FileManager.default.fileExists(atPath: vaultFileURL().path)
        var entries = loadVaultLocked()
        if let existing = entries[account], !existing.isEmpty {
            return existing
        }

        if !vaultExists, let migrated = migrateLegacyItemLocked(account: account) {
            entries[account] = migrated
            persistVaultLocked(entries)
            return migrated
        }

        return UserDefaults.standard.string(forKey: "tb_kc_fallback_\(account)")
    }

    public static func delete(account: String) {
        lock.lock()
        defer { lock.unlock() }

        let vaultExists = FileManager.default.fileExists(atPath: vaultFileURL().path)
        var entries = loadVaultLocked()
        if entries.removeValue(forKey: account) != nil {
            persistVaultLocked(entries)
        }
        UserDefaults.standard.removeObject(forKey: "tb_kc_fallback_\(account)")
        if !vaultExists {
            deleteLegacyKeychainItemSilently(account: account)
        }
    }

    // MARK: - Testable AES-256-GCM Vault Codec

    public static func encryptVaultEntries(_ entries: [String: String], key: SymmetricKey) throws -> Data {
        let plaintext = try JSONEncoder().encode(entries)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw CocoaError(.coderInvalidValue)
        }
        return combined
    }

    public static func decryptVaultEntries(_ combinedData: Data, key: SymmetricKey) throws -> [String: String] {
        let box = try AES.GCM.SealedBox(combined: combinedData)
        let plaintext = try AES.GCM.open(box, using: key)
        return try JSONDecoder().decode([String: String].self, from: plaintext)
    }

    // MARK: - Vault File & Hardware Key Derivation

    private static func vaultDirectoryURL() -> URL {
        let dir = ThingsSQLiteDatabase.sharedHostSupportDirectoryURL()
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        return dir
    }

    private static func vaultFileURL() -> URL {
        vaultDirectoryURL().appendingPathComponent(".credentials_v2.vault")
    }

    private static func masterKeyFileURL() -> URL {
        vaultDirectoryURL().appendingPathComponent(".credentials_v2.key")
    }

    private static func hardwarePlatformUUID() -> String {
        #if os(macOS)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return "thingsbook-macos-vault-fallback" }
        defer { IOObjectRelease(service) }
        if let cfProp = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
           !cfProp.isEmpty {
            return cfProp
        }
        return "thingsbook-macos-vault-fallback"
        #else
        let saltKey = "tb_ios_vault_device_salt_v2"
        if let existing = UserDefaults.standard.string(forKey: saltKey), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: saltKey)
        return generated
        #endif
    }

    private static func resolveVaultSymmetricKeyLocked() -> SymmetricKey {
        let keyURL = masterKeyFileURL()
        var rawKeyBytes: Data?
        if let existing = try? Data(contentsOf: keyURL), existing.count == 32 {
            rawKeyBytes = existing
        } else {
            var generated = [UInt8](repeating: 0, count: 32)
            _ = SecRandomCopyBytes(kSecRandomDefault, generated.count, &generated)
            let data = Data(generated)
            try? data.write(to: keyURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
            rawKeyBytes = data
        }

        let ikm = SymmetricKey(data: rawKeyBytes ?? Data(repeating: 0x5A, count: 32))
        let salt = Data(hardwarePlatformUUID().utf8)
        let info = Data("com.thingsbook.macos.credentials.v2".utf8)
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: info,
            outputByteCount: 32
        )
    }

    private static func loadVaultLocked() -> [String: String] {
        if let cached = cachedEntries {
            return cached
        }
        let url = vaultFileURL()
        guard let rawData = try? Data(contentsOf: url), !rawData.isEmpty else {
            cachedEntries = [:]
            return [:]
        }
        let key = resolveVaultSymmetricKeyLocked()
        let decoded = (try? decryptVaultEntries(rawData, key: key)) ?? [:]
        cachedEntries = decoded
        return decoded
    }

    private static func persistVaultLocked(_ entries: [String: String]) {
        cachedEntries = entries
        let url = vaultFileURL()
        let key = resolveVaultSymmetricKeyLocked()
        guard let encrypted = try? encryptVaultEntries(entries, key: key) else { return }
        try? encrypted.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: - One-Time Silent Legacy Keychain Migration & Cleanup

    private static var isRunningHostedMacApp: Bool {
        #if os(macOS)
        return Bundle.main.bundleIdentifier == legacyServiceName
        #else
        return false
        #endif
    }

    private static func legacyKeychainItemExistsWithoutPrompt(account: String) -> Bool {
        let metaQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyServiceName,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var attrs: CFTypeRef?
        let status = SecItemCopyMatching(metaQuery as CFDictionary, &attrs)
        return status == errSecSuccess
    }

    private static func readLegacyKeychainStringSilently(account: String) -> (value: String?, status: OSStatus) {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyServiceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8) {
            return (str, status)
        }
        return (nil, status)
    }

    private static func deleteLegacyKeychainItemSilently(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyServiceName,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func purgeAllLegacyKeychainItemsSilently() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyServiceName
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func migrateLegacyItemLocked(account: String) -> String? {
        guard isRunningHostedMacApp else { return nil }
        guard legacyKeychainItemExistsWithoutPrompt(account: account) else { return nil }

        // 1. Always attempt non-interactive silent read first (zero UI prompts).
        let silent = readLegacyKeychainStringSilently(account: account)
        if let val = silent.value, !val.isEmpty {
            deleteLegacyKeychainItemSilently(account: account)
            return val
        }

        // 2. Secondary tokens (Google Tasks / Google Calendar) are also backed up in Firestore
        // (/users/{uid}/integrations/*), so never trigger a second Keychain prompt for them — delete stale ACL item!
        guard account == primaryAuthAccount else {
            deleteLegacyKeychainItemSilently(account: account)
            return nil
        }

        // 3. One-time migration for primary Firebase session if not yet attempted:
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migrationDefaultsKey) else {
            purgeAllLegacyKeychainItemsSilently()
            return nil
        }
        defaults.set(true, forKey: migrationDefaultsKey)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyServiceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        purgeAllLegacyKeychainItemsSilently()
        if status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8), !str.isEmpty {
            return str
        }
        return nil
    }
}
