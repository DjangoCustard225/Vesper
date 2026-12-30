import Foundation

/// Watch history in a backup, and bringing it in on another device.
extension WatchProgress {
    /// Adds what `other` has. Of the same movie or episode, whichever was watched last counts, and marking
    /// a whole show watched counts over what was watched of it before.
    public mutating func merge(_ other: WatchProgress) {
        var newest = Newest()
        var kept: [WatchRecord] = []
        let restored = other.records.map { record in
            // The accounts these came from may not be on this device.
            var record = record
            record.importedFromTrakt = nil
            record.importedFromSimkl = nil
            return record
        }
        // At the same moment, this device's own comes first.
        let all = (records + restored).enumerated().sorted {
            ($1.element.updatedAt, $0.offset) < ($0.element.updatedAt, $1.offset)
        }
        for (_, record) in all where newest.accepts(record) { kept.append(record) }
        records = kept
        notes = (notes ?? [:]).merging(other.notes ?? [:]) { mine, _ in mine }
        trim()
    }

    /// Goes through records from the newest on, and turns down what a newer one makes out of date.
    private struct Newest {
        private var seen = Set<String>()
        private var marked = Set<String>()

        mutating func accepts(_ record: WatchRecord) -> Bool {
            let aliases = MediaIdentity.aliases(record.media)
            guard marked.isDisjoint(with: aliases) else { return false }
            let part =
                record.media.type == "movie" ? "" : record.episodeKey ?? record.videoID ?? "watched"
            let names = Set(aliases.map { $0 + "|" + part })
            guard seen.isDisjoint(with: names) else { return false }
            seen.formUnion(names)
            if record.media.type == "series", record.videoID == nil { marked.formUnion(aliases) }
            return true
        }
    }
}
