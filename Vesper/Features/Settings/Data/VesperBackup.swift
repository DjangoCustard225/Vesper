import Foundation
import UsenetEngine
import VesperCore

/// A backup file holding any of the library, watch history, add-ons and API keys. Older library-only backups
/// still import.
///
/// Each part is stored as the same JSON Vesper saves it in, so the file stays readable:
/// `{"format": "vesper-backup", "version": 1, "library": …, "history": …, "addons": […], "keys": {"tmdb": …}}`.
enum VesperBackup {
    struct Parts: OptionSet {
        let rawValue: Int
        static let library = Parts(rawValue: 1 << 0)
        static let addons = Parts(rawValue: 1 << 1)
        static let keys = Parts(rawValue: 1 << 2)
        static let history = Parts(rawValue: 1 << 3)
    }

    /// What a backup file holds, each part still encoded.
    struct Contents: Sendable {
        var library: Data?
        var history: WatchProgress?
        var addons: [InstalledAddon]?
        var keys: [String: Data] = [:]
    }

    enum BackupError: LocalizedError {
        case invalid, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalid: "This isn’t a Vesper backup."
            case .tooLarge: "This backup is too large."
            }
        }
    }

    private static let format = "vesper-backup"
    private static let maximumSize = 16 * 1024 * 1024

    // MARK: - Export

    @MainActor
    static func export(_ parts: Parts, store: AppStore) throws -> Data {
        var root: [String: Any] = ["format": format, "version": 1]
        if parts.contains(.library) {
            root["library"] = try JSONSerialization.jsonObject(with: try store.exportLibrary())
        }
        if parts.contains(.history) {
            root["history"] = try JSONSerialization.jsonObject(with: try store.history.export())
        }
        if parts.contains(.addons) {
            root["addons"] = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(store.addons))
        }
        if parts.contains(.keys) {
            var keys: [String: Any] = [:]
            for credential in BackupCredential.all {
                guard let data = try credential.read() else { continue }
                keys[credential.name] = try JSONSerialization.jsonObject(
                    with: data, options: .fragmentsAllowed)
            }
            root["keys"] = keys
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: - Import

    /// Reads and checks a backup file the user chose. Runs off the main actor.
    static func read(_ url: URL) throws -> Contents {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maximumSize else { throw BackupError.tooLarge }
        return try parse(try Data(contentsOf: url))
    }

    static func parse(_ data: Data) throws -> Contents {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            root["format"] as? String == format
        else {
            // A library backup from an older version.
            _ = try LibraryRepository.decode(data)
            return Contents(library: data)
        }
        var contents = Contents()
        if let library = root["library"] {
            let data = try JSONSerialization.data(withJSONObject: library)
            _ = try LibraryRepository.decode(data)
            contents.library = data
        }
        if let history = root["history"] {
            contents.history = try WatchProgressRepository.decode(
                try JSONSerialization.data(withJSONObject: history))
        }
        if let addons = root["addons"] {
            let data = try JSONSerialization.data(withJSONObject: addons)
            guard let decoded = try? JSONDecoder().decode([InstalledAddon].self, from: data) else {
                throw BackupError.invalid
            }
            contents.addons = decoded
        }
        if let keys = root["keys"] as? [String: Any] {
            for (name, value) in keys {
                contents.keys[name] = try JSONSerialization.data(
                    withJSONObject: value, options: .fragmentsAllowed)
            }
        }
        guard
            contents.library != nil || contents.history != nil || contents.addons != nil
                || !contents.keys.isEmpty
        else {
            throw BackupError.invalid
        }
        return contents
    }

    /// Restores everything in `contents`: the library and watch history are merged, new add-ons are added after the
    /// installed ones, and keys replace this device's. Returns a summary for the user.
    @MainActor
    static func restore(_ contents: Contents, store: AppStore) async throws -> String {
        var restored: [String] = []
        if let library = contents.library {
            try await store.restoreLibrary(library)
            restored.append("library merged")
        }
        if let history = contents.history {
            guard await store.history.restore(history) else { throw WatchProgressError.writeFailed }
            store.userDataChanged()
            restored.append("watch history merged")
        }
        if let addons = contents.addons {
            let added = try store.importAddons(addons)
            restored.append(added == 1 ? "1 add-on added" : "\(added) add-ons added")
        }
        if !contents.keys.isEmpty {
            var names: [String] = []
            for credential in BackupCredential.all {
                guard let data = contents.keys[credential.name] else { continue }
                // A key this version can't read is skipped; the rest still restore.
                if (try? credential.write(data)) != nil { names.append(credential.title) }
            }
            store.reloadCredentials()
            restored.append(names.isEmpty ? "no keys restored" : "keys for " + names.joined(separator: ", "))
        }
        return "Restored: " + restored.joined(separator: "; ") + "."
    }
}

/// An API key or Usenet provider a backup can hold. Trakt and Simkl sign-ins are left out: their
/// tokens are replaced on every refresh, so a restored copy would sign the original device out.
@MainActor
private struct BackupCredential {
    let name: String
    let title: String
    /// This device's saved value, encoded, or nil when there is none.
    let read: () throws -> Data?
    let write: (Data) throws -> Void

    private init<Value: Codable>(_ name: String, _ title: String, _ key: SecureStorage.Key<Value>) {
        self.name = name
        self.title = title
        read = { try SecureStorage.load(key).map { try JSONEncoder().encode($0) } }
        write = { try SecureStorage.save(try JSONDecoder().decode(Value.self, from: $0), for: key) }
    }

    static let all: [BackupCredential] = [
        BackupCredential("tmdb", "TMDB", .tmdbCredential),
        BackupCredential("mdblist", "MDBList", .mdblistKey),
        BackupCredential("subdl", "SubDL", .subdlAPIKey),
        BackupCredential("tvdb", "TVDB", .tvdbCredentials),
        BackupCredential("nzbfinder", "NZBFinder", .nzbfinderAPIKey),
        BackupCredential("usenet", "Usenet", .usenetProvider),
        BackupCredential("usenetBackups", "Usenet backups", .usenetBackupProviders),
    ]
}
