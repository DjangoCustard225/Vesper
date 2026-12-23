import Foundation

/// Deletes old files from places Vesper only keeps things for a while. Age is the last change to a
/// file, so anything recently written or in use stays.
public enum CacheSweep {
    /// Deletes what is directly in `directory`, or in its folders too when `deep`, last changed more than
    /// `age` seconds ago and accepted by `include`. Returns how many bytes it freed.
    @discardableResult
    public static func removeFiles(
        in directory: URL, olderThan age: TimeInterval, deep: Bool = false, now: Date = Date(),
        including include: (URL) -> Bool = { _ in true }
    ) -> Int {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey, .fileSizeKey]
        let entries =
            (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        var freed = 0
        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: keys) else { continue }
            let isFolder = values.isDirectory == true
            if deep, isFolder {
                freed += removeFiles(in: entry, olderThan: age, deep: true, now: now, including: include)
                continue
            }
            guard include(entry), now.timeIntervalSince(newestChange(entry, values, isFolder)) > age else {
                continue
            }
            let size = isFolder ? size(of: entry) : values.fileSize ?? 0
            if (try? FileManager.default.removeItem(at: entry)) != nil { freed += size }
        }
        return freed
    }

    /// A folder's own date doesn't move when a file inside is written to, so its files count as well.
    private static func newestChange(_ url: URL, _ values: URLResourceValues, _ isFolder: Bool) -> Date {
        let own = values.contentModificationDate ?? .now
        guard isFolder else { return own }
        return files(in: url).reduce(own) { newest, file in
            let date = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
            return max(newest, date ?? .distantPast)
        }
    }

    /// How many bytes the files in a folder take up.
    public static func size(of url: URL) -> Int {
        files(in: url).reduce(0) {
            $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private static func files(in url: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        return FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys)?
            .compactMap { $0 as? URL } ?? []
    }
}
