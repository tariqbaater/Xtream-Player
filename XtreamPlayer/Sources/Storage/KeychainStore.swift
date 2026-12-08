import Foundation
import Security

/// The secret part of a remembered source. One item per source lives in the
/// Keychain, keyed by the source's stable id; the non-secret metadata stays in
/// `sources.json`. Nothing here is ever written to `UserDefaults` or to a
/// plaintext file.
struct SourceSecrets: Codable {
    var password: String?
    var m3uURL: String?
    var m3uText: String?

    var isEmpty: Bool {
        password == nil && m3uURL == nil && m3uText == nil
    }
}

/// Minimal generic-password store. The legacy Keychain API is used on purpose:
/// `SecItem*` marks an ad-hoc signed app as the item's *owner*, so after
/// `build.sh` re-signs the binary, updates and deletes fail with
/// "Invalid attempt to change the owner". The older find/modify/delete calls
/// keep working across rebuilds and need no access-group entitlement.
/// If a Keychain call fails, callers keep the credentials in memory for that
/// launch and leave any existing plaintext file untouched rather than silently
/// dropping them.
enum KeychainStore {
    private static let service = "com.tariq.XtreamPlayer.credentials"
    /// TMDb is an optional user setting, not a source credential. Keeping it
    /// under a separate service means "Sign Out" never deletes it by accident.
    private static let tmdbService = "com.tariq.XtreamPlayer.tmdb"
    private static let tmdbAccount = "api-key"
    /// Subtitles are another optional user setting, not a source credential.
    private static let openSubtitlesService = "com.tariq.XtreamPlayer.opensubtitles"
    private static let openSubtitlesAccount = "credential"

    /// Returns the item reference and its payload together, so modify/delete
    /// can act on the exact item that was found.
    private static func find(
        _ account: String,
        service: String = KeychainStore.service
    ) -> (item: SecKeychainItem, data: Data)? {
        var length: UInt32 = 0
        var raw: UnsafeMutableRawPointer?
        var item: SecKeychainItem?
        let status = SecKeychainFindGenericPassword(
            nil,
            UInt32(service.utf8.count), service,
            UInt32(account.utf8.count), account,
            &length, &raw, &item
        )
        guard status == errSecSuccess, let item, let raw else { return nil }
        let data = Data(bytes: raw, count: Int(length))
        SecKeychainItemFreeContent(nil, raw)
        return (item, data)
    }

    static func load(for account: String) -> SourceSecrets? {
        guard let found = find(account) else { return nil }
        return try? JSONDecoder().decode(SourceSecrets.self, from: found.data)
    }

    @discardableResult
    static func save(_ secrets: SourceSecrets, for account: String) -> Bool {
        guard let data = try? JSONEncoder().encode(secrets) else { return false }
        let bytes = Array(data)
        if let found = find(account) {
            return SecKeychainItemModifyAttributesAndData(
                found.item, nil, UInt32(bytes.count), bytes
            ) == errSecSuccess
        }
        return SecKeychainAddGenericPassword(
            nil,
            UInt32(service.utf8.count), service,
            UInt32(account.utf8.count), account,
            UInt32(bytes.count), bytes, nil
        ) == errSecSuccess
    }

    @discardableResult
    static func delete(for account: String) -> Bool {
        guard let found = find(account) else { return false }
        return SecKeychainItemDelete(found.item) == errSecSuccess
    }

    // MARK: TMDb key

    static func loadTMDbCredential() -> TMDbCredential? {
        guard let found = find(tmdbAccount, service: tmdbService) else { return nil }
        return try? JSONDecoder().decode(TMDbCredential.self, from: found.data)
    }

    @discardableResult
    static func saveTMDbCredential(_ credential: TMDbCredential) -> Bool {
        guard let data = try? JSONEncoder().encode(credential) else { return false }
        let bytes = Array(data)
        if let found = find(tmdbAccount, service: tmdbService) {
            return SecKeychainItemModifyAttributesAndData(
                found.item, nil, UInt32(bytes.count), bytes
            ) == errSecSuccess
        }
        return SecKeychainAddGenericPassword(
            nil,
            UInt32(tmdbService.utf8.count), tmdbService,
            UInt32(tmdbAccount.utf8.count), tmdbAccount,
            UInt32(bytes.count), bytes, nil
        ) == errSecSuccess
    }

    /// Missing is already the desired state, so it counts as success. Only a
    /// real Keychain failure is reported back to the settings UI.
    @discardableResult
    static func deleteTMDbCredential() -> Bool {
        guard let found = find(tmdbAccount, service: tmdbService) else { return true }
        return SecKeychainItemDelete(found.item) == errSecSuccess
    }

    // MARK: OpenSubtitles credential

    static func loadOpenSubtitlesCredential() -> OpenSubtitlesCredential? {
        guard let found = find(openSubtitlesAccount, service: openSubtitlesService) else { return nil }
        return try? JSONDecoder().decode(OpenSubtitlesCredential.self, from: found.data)
    }

    @discardableResult
    static func saveOpenSubtitlesCredential(_ credential: OpenSubtitlesCredential) -> Bool {
        guard let data = try? JSONEncoder().encode(credential) else { return false }
        let bytes = Array(data)
        if let found = find(openSubtitlesAccount, service: openSubtitlesService) {
            return SecKeychainItemModifyAttributesAndData(
                found.item, nil, UInt32(bytes.count), bytes
            ) == errSecSuccess
        }
        return SecKeychainAddGenericPassword(
            nil,
            UInt32(openSubtitlesService.utf8.count), openSubtitlesService,
            UInt32(openSubtitlesAccount.utf8.count), openSubtitlesAccount,
            UInt32(bytes.count), bytes, nil
        ) == errSecSuccess
    }

    @discardableResult
    static func deleteOpenSubtitlesCredential() -> Bool {
        guard let found = find(openSubtitlesAccount, service: openSubtitlesService) else { return true }
        return SecKeychainItemDelete(found.item) == errSecSuccess
    }

    /// Removes every item for this app's service, including orphans left by a
    /// source that was removed under an older binary.
    @discardableResult
    static func deleteAll() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true
        ]
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return false }
        let refs = found as? [SecKeychainItem] ?? []
        var succeeded = true
        for ref in refs {
            if SecKeychainItemDelete(ref) != errSecSuccess { succeeded = false }
        }
        return succeeded
    }
}
