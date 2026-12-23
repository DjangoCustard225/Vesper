import Foundation
import Security
import UsenetEngine
import VesperCore

enum SecureStorage {
    struct Key<Value: Codable>: Sendable {
        fileprivate let account: String
    }

    // Namespace credentials for Vesper's application identity.
    private static let service = AppIdentity.bundleID

    static func load<Value>(_ key: Key<Value>) throws -> Value? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: key.account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw StorageError.keychainRead }
        guard let data = result as? Data, let value = try? JSONDecoder().decode(Value.self, from: data) else {
            throw StorageError.unreadable
        }
        return value
    }

    /// Everything Vesper keeps in the Keychain, read with one query. Launch reads several values,
    /// and one query is cheaper than one each.
    struct Snapshot {
        /// nil when the combined read failed; values are then read one at a time.
        fileprivate let items: [String: Data]?

        var isReadable: Bool { items != nil }

        func load<Value>(_ key: Key<Value>) throws -> Value? {
            guard let items else { return try SecureStorage.load(key) }
            guard let data = items[key.account] else { return nil }
            guard let value = try? JSONDecoder().decode(Value.self, from: data) else {
                throw StorageError.unreadable
            }
            return value
        }

        /// Unknown after a failed read counts as present, so cleanup still runs.
        func contains<Value>(_ key: Key<Value>) -> Bool { items.map { $0[key.account] != nil } ?? true }
    }

    static func snapshot() -> Snapshot {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecReturnAttributes as String: true, kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return Snapshot(items: [:]) }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else {
            return Snapshot(items: nil)
        }
        var items: [String: Data] = [:]
        for row in rows {
            if let account = row[kSecAttrAccount as String] as? String,
                let data = row[kSecValueData as String] as? Data
            {
                items[account] = data
            }
        }
        return Snapshot(items: items)
    }

    static func save<Value>(_ value: Value, for key: Key<Value>) throws {
        let data = try JSONEncoder().encode(value)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: key.account,
        ]
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StorageError.keychain }
    }

    static func delete<Value>(_ key: Key<Value>) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: key.account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.keychain }
    }
}

extension SecureStorage.Key where Value == [InstalledAddon] {
    static var addons: Self { Self(account: "addons") }
}

extension SecureStorage.Key where Value == String {
    static var nzbfinderAPIKey: Self { Self(account: "nzbfinderAPIKey") }

    static var tmdbCredential: Self { Self(account: "tmdbCredential") }
    static var mdblistKey: Self { Self(account: "mdblistKey") }

    static var heroCatalog: Self { Self(account: "heroCatalog") }
    /// What earlier versions saved for fanart.tv, kept only so it can be deleted.
    static var retiredFanart: [Self] { [Self(account: "fanartCredentials"), Self(account: "fanartKey")] }
}

extension SecureStorage.Key where Value == CatalogPreferences {
    static var catalogPreferences: Self { Self(account: "catalogPreferences") }
}

extension SecureStorage.Key where Value == TVDBCredentials {
    static var tvdbCredentials: Self { Self(account: "tvdbCredentials") }
}

extension SecureStorage.Key where Value == TraktTokens {
    static var traktTokens: Self { Self(account: "traktTokens") }
}

enum StorageError: LocalizedError {
    case keychain, keychainRead, unreadable

    var errorDescription: String? {
        switch self {
        case .keychain: "Couldn’t save securely. Unlock your device and try again."
        case .keychainRead:
            "Couldn’t read saved settings securely. They have been preserved. Unlock your device and try again."
        case .unreadable: "Saved settings couldn’t be read. Their original data has been preserved."
        }
    }
}

/// Keychain survives deleting the app, so a reinstalled Vesper would still find the Trakt and
/// Simkl logins of its previous copy. A copy with no data of its own is a fresh install, and starts
/// signed out of both. Updates keep their logins: they already have data or the marker.
enum FreshInstall {
    private static let supportDirectory = LibraryStorage.url.deletingLastPathComponent()
    private static var marker: URL { supportDirectory.appending(path: "install-marker") }

    /// Runs at launch, before the logins are read.
    static func signOutOfTrackingIfNeeded() {
        let manager = FileManager.default
        if manager.fileExists(atPath: marker.path) { return }
        let existing = ["library.json", "trakt-sync.json", "simkl-sync.json"].contains {
            manager.fileExists(atPath: supportDirectory.appending(path: $0).path)
        }
        let defaults = UserDefaults.standard
        let configured = ["simklScrobbling", "traktScrobbling", "traktSyncHistory"].contains {
            defaults.object(forKey: $0) != nil
        }
        if !existing && !configured {
            try? SecureStorage.delete(.traktTokens)
            try? SecureStorage.delete(.simklTokens)
        }
        try? manager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        manager.createFile(atPath: marker.path, contents: Data())
    }
}

enum LibraryStorage {
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Vesper/library.json")
    }

    static var repository: LibraryRepository { LibraryRepository(url: url) }

    static func load() throws -> (state: LibraryState, recovered: Bool) {
        if FileManager.default.fileExists(atPath: url.path)
            || FileManager.default.fileExists(atPath: repository.backupURL.path)
        {
            return try repository.load()
        }
        let legacy = url.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "SwiftStream/library.json")
        guard FileManager.default.fileExists(atPath: legacy.path) else { return (LibraryState(), false) }
        let state = try LibraryRepository.decode(Data(contentsOf: legacy))
        try repository.save(state)
        return (state, false)
    }
}

enum WatchProgressStorage {
    static var repository: WatchProgressRepository {
        WatchProgressRepository(
            url: LibraryStorage.url.deletingLastPathComponent().appending(path: "watch-progress.json"))
    }
}

extension SecureStorage.Key where Value == UsenetProvider {
    static var usenetProvider: Self { Self(account: "usenetProvider") }
}

extension SecureStorage.Key where Value == String {
    static func archivePassword(_ id: UUID) -> Self {
        Self(account: "usenetArchivePassword:" + id.uuidString)
    }
}

extension SecureStorage.Key where Value == [UsenetProvider] {
    static var usenetBackupProviders: Self { Self(account: "usenetBackupProviders") }
}

extension SecureStorage.Key where Value == SimklTokens {
    static var simklTokens: Self { Self(account: "simklTokens") }
}

extension SecureStorage.Key where Value == String {
    static var subdlAPIKey: Self { Self(account: "subdlAPIKey") }
}
