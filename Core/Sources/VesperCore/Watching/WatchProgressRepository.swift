import Foundation

public enum WatchProgressError: Error, LocalizedError {
    case unreadable, unsupportedVersion, writeFailed

    public var errorDescription: String? {
        switch self {
        case .unreadable: "Saved watch progress couldn’t be read. Its files have been preserved."
        case .unsupportedVersion:
            "Watch progress was saved by a newer Vesper version. Its files have been preserved."
        case .writeFailed: "Couldn’t save watch progress. Your previous progress has been kept."
        }
    }
}

public struct WatchProgressRepository: Sendable {
    private struct Envelope: Codable {
        let version: Int
        let progress: WatchProgress
    }

    private struct Header: Decodable { let version: Int }
    public let url: URL

    public var backupURL: URL { url.appendingPathExtension("backup") }
    private let write: @Sendable (Data, URL) throws -> Void

    public init(url: URL) {
        self.init(url: url, write: { try PersistenceIO.write($0, $1) })
    }

    public init(url: URL, write: @escaping @Sendable (Data, URL) throws -> Void) {
        self.url = url
        self.write = write
    }

    public static func decode(_ data: Data) throws -> WatchProgress {
        guard data.count <= 8 * 1024 * 1024 else { throw WatchProgressError.unreadable }
        let decoder = JSONDecoder()
        let value = try? decoder.decode(Envelope.self, from: data)
        // Reading the version alone goes through the whole file again, so it's done only when the rest
        // didn't decode, to tell a newer version's file from a damaged one.
        guard let version = value?.version ?? (try? decoder.decode(Header.self, from: data))?.version else {
            throw WatchProgressError.unreadable
        }
        guard (1...3).contains(version) else { throw WatchProgressError.unsupportedVersion }
        guard let value, value.progress.isValid else { throw WatchProgressError.unreadable }
        return value.progress
    }

    /// As it is stored, for a backup.
    public static func encode(_ progress: WatchProgress) throws -> Data {
        try JSONEncoder().encode(Envelope(version: 3, progress: progress))
    }

    private func read(_ url: URL) throws -> Data {
        do {
            return try PersistenceIO.read(url, maximumBytes: 8 * 1024 * 1024)
        } catch PersistenceIO.ReadError.tooLarge {
            throw WatchProgressError.unreadable
        }
    }

    public func load() throws -> (state: WatchProgress, recovered: Bool) {
        let loaded = try loadStoredProgress()
        // Remove retired source selections without rotating or merging progress backups.
        // Launch waits for this, so files are only decoded again if they mention one.
        for file in [url, backupURL] {
            guard let data = try? read(file), data.range(of: Data("\"lastStream\"".utf8)) != nil,
                let state = try? Self.decode(data),
                let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let progress = envelope["progress"] as? [String: Any],
                let records = progress["records"] as? [[String: Any]],
                records.contains(where: { $0["lastStream"] != nil })
            else { continue }
            do {
                try write(JSONEncoder().encode(Envelope(version: 3, progress: state)), file)
                try PersistenceIO.excludeFromBackup(file)
            } catch { throw WatchProgressError.writeFailed }
        }
        return loaded
    }

    private func loadStoredProgress() throws -> (state: WatchProgress, recovered: Bool) {
        let manager = FileManager.default
        if manager.fileExists(atPath: url.path) {
            do { return (try Self.decode(read(url)), false) } catch WatchProgressError.unsupportedVersion {
                throw WatchProgressError.unsupportedVersion
            } catch {}
        } else if !manager.fileExists(atPath: backupURL.path) {
            return (WatchProgress(), false)
        }
        guard let data = try? read(backupURL), let state = try? Self.decode(data) else {
            throw WatchProgressError.unreadable
        }
        return (state, true)
    }

    public func save(_ state: WatchProgress) throws { _ = try save(state, replacing: nil) }

    /// Saves `state` and returns what was written. `current` is what this process last wrote here,
    /// already checked and current: it becomes the backup as it is, instead of the file being read,
    /// decoded and encoded again on every playback checkpoint.
    func save(_ state: WatchProgress, replacing current: Data?) throws -> Data {
        guard state.isValid else { throw WatchProgressError.writeFailed }
        let data = try JSONEncoder().encode(Envelope(version: 3, progress: state))
        _ = try Self.decode(data)
        do {
            let manager = FileManager.default
            try manager.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let current {
                try write(current, backupURL)
                try PersistenceIO.excludeFromBackup(backupURL)
            } else if manager.fileExists(atPath: url.path) {
                let old = try read(url)
                do {
                    let previous = try Self.decode(old)
                    try write(JSONEncoder().encode(Envelope(version: 3, progress: previous)), backupURL)
                    try PersistenceIO.excludeFromBackup(backupURL)
                } catch WatchProgressError.unsupportedVersion {
                    throw WatchProgressError.unsupportedVersion
                } catch WatchProgressError.unreadable {
                    let preserved = url.appendingPathExtension("corrupt-" + UUID().uuidString)
                    try write(old, preserved)
                    try PersistenceIO.excludeFromBackup(preserved)
                }
            }
            try write(data, url)
            try PersistenceIO.excludeFromBackup(url)
        } catch let error as WatchProgressError { throw error } catch { throw WatchProgressError.writeFailed }
        return data
    }
}
