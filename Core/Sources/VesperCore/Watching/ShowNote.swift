import Foundation

/// What was found out about a show that its watched episodes alone don't say.
struct ShowNote: Codable, Sendable, Equatable {
    /// Every episode that was out had been watched, and how many that was. Fewer watched now means that it
    /// no longer holds.
    var finishedEpisodes: Int?
    /// An episode came out after the show was marked as watched.
    var hasNewEpisode: Bool?
    /// When it was taken out of Up Next. Watching more of it brings it back.
    var removedFromUpNext: Date?
}

extension WatchProgress {
    /// Remembers whether every episode of a show that is out has been watched, which takes its list of
    /// episodes to know. Returns whether that was news.
    @discardableResult public mutating func note(_ show: MediaItem, isFinished: Bool) -> Bool {
        guard show.type == "series", isWatched(show) != isFinished else { return false }
        let before = note(for: show)
        clearStanding(of: show)
        if isWatched(show) != isFinished {
            var note = note(for: show)
            if isFinished {
                // None of a show that hasn't started yet.
                let watched = WatchStatusIndex(self).watchedEpisodes(of: show)
                note.finishedEpisodes = watched > 0 ? watched : nil
            } else {
                note.hasNewEpisode = true
            }
            set(note, for: show)
        }
        return note(for: show) != before
    }

    /// Takes a show out of Up Next until more of it is watched.
    public mutating func removeFromUpNext(_ show: MediaItem, now: Date = Date()) {
        var note = note(for: show)
        note.removedFromUpNext = now
        set(note, for: show)
    }

    func isRemovedFromUpNext(aliases: Set<String>, since date: Date) -> Bool {
        guard let notes else { return false }
        return aliases.contains { (notes[$0]?.removedFromUpNext).map { $0 >= date } ?? false }
    }

    /// Whether the show was finished has to be found out again.
    mutating func clearStanding(of show: MediaItem) {
        guard notes != nil else { return }
        var note = note(for: show)
        note.finishedEpisodes = nil
        note.hasNewEpisode = nil
        set(note, for: show)
    }

    private func note(for show: MediaItem) -> ShowNote {
        guard let notes else { return ShowNote() }
        return MediaIdentity.aliases(show).sorted().compactMap { notes[$0] }.first ?? ShowNote()
    }

    private mutating func set(_ note: ShowNote, for show: MediaItem) {
        var notes = notes ?? [:]
        for alias in MediaIdentity.aliases(show) { notes[alias] = note == ShowNote() ? nil : note }
        if notes.count > Self.limit {
            let known = records.reduce(into: Set<String>()) { $0.formUnion(MediaIdentity.aliases($1.media)) }
            notes = notes.filter { known.contains($0.key) }
        }
        self.notes = notes.isEmpty ? nil : notes
    }
}
