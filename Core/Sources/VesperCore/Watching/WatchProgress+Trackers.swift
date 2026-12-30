import Foundation

/// Bringing in what Trakt and Simkl say was watched. Both speak the same terms here, so Simkl's history
/// goes through the Trakt merge with the marks swapped.
extension WatchProgress {
    /// Replaces what was imported from Trakt before. `pending` holds changes made here that Trakt
    /// doesn't know of yet, which win over what it says.
    public mutating func mergeTrakt(
        _ entries: [TraktWatchedEntry], pending: [TraktHistoryChange] = []
    ) {
        var merge = TrackerMerge(records: records, pending: pending)
        // Huge accounts are cut off at the most the history holds.
        for entry in entries.sorted(by: { $0.watchedAt > $1.watchedAt }).prefix(Self.limit) {
            merge.add(entry)
        }
        records = merge.result
        sortAndTrim()
    }

    /// Replaces imported episode state for one title and retains imports for other titles.
    public mutating func replaceTraktHistory(
        for media: MediaItem, with entries: [TraktWatchedEntry], pending: [TraktHistoryChange] = []
    ) {
        guard media.type == "series" else { return }
        let otherImports = records.filter {
            $0.importedFromTrakt == true && !$0.media.isSameTitle(as: media)
        }
        mergeTrakt(entries.filter { $0.media.isSameTitle(as: media) }, pending: pending)
        addMissing(otherImports)
    }

    public mutating func mergeSimkl(_ entries: [TraktWatchedEntry], pending: [TraktHistoryChange]) {
        let trakt = records.filter { $0.importedFromTrakt == true }
        records.removeAll { $0.importedFromTrakt == true }
        // Marked as Trakt's for the merge, so it replaces Simkl's earlier imports.
        for index in records.indices {
            records[index].importedFromTrakt = records[index].importedFromSimkl
            records[index].importedFromSimkl = nil
        }
        mergeTrakt(entries, pending: pending)
        for index in records.indices {
            let record = records[index]
            let isOnTrakt = trakt.contains {
                $0.media.isSameTitle(as: record.media) && $0.episodeKey == record.episodeKey
            }
            records[index].importedFromSimkl = record.importedFromTrakt
            records[index].importedFromTrakt = isOnTrakt ? true : nil
        }
        addMissing(trakt)
    }

    /// Keeps what came from Trakt as if it had been watched here.
    public mutating func detachTrakt() {
        for index in records.indices { records[index].importedFromTrakt = nil }
    }

    private mutating func addMissing(_ others: [WatchRecord]) {
        let known = Set(records.map(\.id))
        records.append(contentsOf: others.filter { !known.contains($0.id) })
        sortAndTrim()
    }

    private mutating func sortAndTrim() {
        records.sort { $0.updatedAt > $1.updatedAt }
        trim()
    }
}

/// Fits a tracker's history into the one kept here. A tracker only says what was watched and when, never
/// how far, and something watched here since then stays as it is.
///
/// Titles are looked up by all their IDs at once, as each service may know a title by a different one.
private struct TrackerMerge {
    private typealias Positions = [String: Set<Int>]

    /// What was watched here, without the tracker's earlier imports.
    private let local: [WatchRecord]
    private let localPositions: Positions
    private let pending: [TraktHistoryChange]
    private let pendingPositions: Positions
    /// The titles already in the history, whose pictures the tracker doesn't have.
    private let knownTitles: [String: MediaItem]

    private var replaced = Set<Int>()
    private var imported: [WatchRecord] = []
    private var seen = Set<String>()

    init(records: [WatchRecord], pending: [TraktHistoryChange]) {
        var titles: [String: MediaItem] = [:]
        for record in records {
            for alias in MediaIdentity.aliases(record.media) where titles[alias] == nil {
                titles[alias] = record.media
            }
        }
        knownTitles = titles
        // One that Simkl also gave is still Simkl's.
        local = records.filter { $0.importedFromTrakt != true || $0.importedFromSimkl == true }.map {
            var record = $0
            if record.importedFromSimkl == true { record.importedFromTrakt = nil }
            return record
        }
        localPositions = Self.positions(of: local.map(\.media))
        self.pending = pending
        pendingPositions = Self.positions(of: pending.map(\.media))
    }

    private static func positions(of titles: [MediaItem]) -> Positions {
        var positions: Positions = [:]
        for (index, title) in titles.enumerated() {
            for alias in MediaIdentity.aliases(title) { positions[alias, default: []].insert(index) }
        }
        return positions
    }

    var result: [WatchRecord] {
        local.indices.filter { !replaced.contains($0) }.map { local[$0] } + imported
    }

    mutating func add(_ entry: TraktWatchedEntry) {
        guard WatchProgress.supports(entry.media) else { return }
        let aliases = MediaIdentity.aliases(entry.media)
        let episode = Self.episodeKey(entry.videoID)
        let names = Set(aliases.map { $0 + ":" + (episode ?? "watched") })
        guard seen.isDisjoint(with: names) else { return }
        seen.formUnion(names)
        guard !hasPendingChange(entry, aliases: aliases, episode: episode) else { return }

        let sameTitle = Set(aliases.flatMap { localPositions[$0] ?? [] }).subtracting(replaced)
        let same = sameTitle.filter { isSame(local[$0], as: entry, episode: episode) }
        // Anything newer here about a whole show, or about this very episode, wins.
        let rivals = entry.videoID == nil ? sameTitle : same
        guard
            !rivals.contains(where: {
                local[$0].updatedAt > entry.watchedAt.addingTimeInterval(1)
                    || Self.stillHasAnEnding(local[$0], despite: entry)
            })
        else { return }

        replaced.formUnion(same)
        let title = aliases.sorted().compactMap { knownTitles[$0] }.first ?? entry.media
        var record = WatchRecord(
            media: WatchProgress.compact(title), videoID: entry.videoID, subtitle: nil, elapsed: 0,
            duration: 0, watched: true, updatedAt: entry.watchedAt)
        record.importedFromTrakt = true
        record.importedFromSimkl = same.contains { local[$0].importedFromSimkl == true } ? true : nil
        imported.append(record)
    }

    private func hasPendingChange(
        _ entry: TraktWatchedEntry, aliases: Set<String>, episode: String?
    ) -> Bool {
        Set(aliases.flatMap { pendingPositions[$0] ?? [] }).contains { index in
            let change = pending[index]
            let isWholeTitle = entry.media.type == "movie" || change.videoID == nil || entry.videoID == nil
            return isWholeTitle || Self.episodeKey(change.videoID) == episode
        }
    }

    /// Whether the tracker calls it watched only because it was stopped here near the end. What is left can
    /// still be watched, so its place is kept. Watched to the end since, the tracker's date is later than
    /// what is left would take. The ten minutes are for an update that was slow to arrive.
    private static func stillHasAnEnding(_ record: WatchRecord, despite entry: TraktWatchedEntry) -> Bool {
        record.isNearlyFinished
            && entry.watchedAt
                < record.updatedAt.addingTimeInterval(max(600, record.duration - record.elapsed))
    }

    private func isSame(_ record: WatchRecord, as entry: TraktWatchedEntry, episode: String?) -> Bool {
        if entry.media.type == "movie" { return true }
        if let episode { return record.episodeKey == episode }
        return record.videoID == entry.videoID
    }

    private static func episodeKey(_ videoID: String?) -> String? {
        TraktClient.episode(videoID).map { "\($0.season):\($0.number)" }
    }
}
