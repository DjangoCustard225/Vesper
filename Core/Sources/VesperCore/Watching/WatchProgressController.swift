import Foundation
import Observation

/// What screens look up in watch progress, worked out off the main actor once per change.
struct WatchProgressSummary: Sendable {
    let index: WatchStatusIndex
    let continueWatching: [WatchRecord]
    let upNextSeeds: [UpNext.Seed]

    init(_ progress: WatchProgress) {
        index = WatchStatusIndex(progress)
        continueWatching = progress.continueWatching
        upNextSeeds = UpNext.homeSeeds(in: progress)
    }
}

/// Serializes read-modify-write operations and publishes state only after durable storage succeeds.
/// An unreadable repository stays read-only so a new session cannot overwrite damaged user data.
@MainActor @Observable
public final class WatchProgressController {
    public private(set) var state = WatchProgress()
    private var statusIndex = WatchStatusIndex()
    /// `state.continueWatching`. It's replaced only when the list changes, so screens that show it
    /// aren't redrawn for unrelated progress.
    public private(set) var continueWatching: [WatchRecord] = []
    /// `UpNext.homeSeeds(in: state)`, kept the same way. A playback checkpoint rarely changes it.
    public private(set) var upNextSeeds: [UpNext.Seed] = []
    public var error: String?
    @ObservationIgnored private let repository: WatchProgressRepository
    @ObservationIgnored private let writer: WatchProgressWriter
    @ObservationIgnored private let noteDelay: Duration
    @ObservationIgnored private var pendingSave: (id: UUID, task: Task<Bool, Never>)?
    @ObservationIgnored private var writable = true
    @ObservationIgnored private var loading: Task<Bool, Never>?
    @ObservationIgnored private var waitingNotes: [(show: MediaItem, isFinished: Bool)] = []

    /// With `loadInBackground`, the file is read and decoded off the main actor so launch isn't held
    /// up. Until it finishes, `state` is empty; changes queue behind the load, and
    /// `waitUntilLoaded()` or `flush()` wait for it.
    public init(
        repository: WatchProgressRepository, loadInBackground: Bool = false, noteDelay: Duration = .seconds(1)
    ) {
        self.repository = repository
        self.noteDelay = noteDelay
        writer = WatchProgressWriter(repository: repository)
        guard loadInBackground else {
            apply(Result { try Self.load(repository) })
            return
        }
        let id = UUID()
        let task = Task<Bool, Never> {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Self.load(repository) }
            }.value
            self.apply(result)
            if self.pendingSave?.id == id { self.pendingSave = nil }
            return true
        }
        pendingSave = (id, task)
        loading = task
    }

    private nonisolated static func load(_ repository: WatchProgressRepository) throws -> (
        state: WatchProgress, summary: WatchProgressSummary, recovered: Bool
    ) {
        let loaded = try repository.load()
        return (loaded.state, WatchProgressSummary(loaded.state), loaded.recovered)
    }

    private func apply(
        _ result: Result<(state: WatchProgress, summary: WatchProgressSummary, recovered: Bool), Error>
    ) {
        switch result {
        case .success(let loaded):
            state = loaded.state
            publish(loaded.summary, indexChanged: true)
            if loaded.recovered { error = "Watch progress was recovered from its last saved copy." }
        case .failure(let failure):
            writable = false
            error = failure.localizedDescription
        }
    }

    /// Replaces only the lookups that changed. A playback checkpoint changes `state` every time, but
    /// usually leaves watched badges and Up Next alone, so posters and episode rows aren't redrawn.
    private func publish(_ summary: WatchProgressSummary, indexChanged: Bool) {
        if indexChanged { statusIndex = summary.index }
        if summary.continueWatching != continueWatching { continueWatching = summary.continueWatching }
        if summary.upNextSeeds != upNextSeeds { upNextSeeds = summary.upNextSeeds }
    }

    /// Returns once saved progress has been read.
    public func waitUntilLoaded() async { _ = await loading?.value }

    /// Reads the file again if it couldn't be read before, as when Vesper was started while the device
    /// was still locked after a restart. Changes stay refused until it has been read.
    public func retryLoading() async {
        await flush()
        guard !writable else { return }
        let repository = repository
        let result = await Task.detached(priority: .userInitiated) {
            Result { try Self.load(repository) }
        }.value
        guard !writable else { return }
        writable = true
        error = nil
        apply(result)
    }

    public func isWatched(_ media: MediaItem, episode: Episode? = nil) -> Bool {
        statusIndex.isWatched(media, episode: episode)
    }

    @discardableResult public func setWatched(
        _ watched: Bool, for item: MediaItem, episode: Episode? = nil
    ) -> Task<Bool, Never> {
        waitingNotes.removeAll { $0.show.isSameTitle(as: item) }
        return commit { proposed in
            proposed.setWatched(watched, for: item, episode: episode)
            return true
        }
    }

    @discardableResult public func removeFromContinueWatching(for item: MediaItem) -> Task<Bool, Never> {
        commit { proposed in
            proposed.removeFromContinueWatching(for: item)
            return true
        }
    }

    @discardableResult public func removeFromUpNext(_ show: MediaItem) -> Task<Bool, Never> {
        commit { proposed in
            proposed.removeFromUpNext(show)
            return true
        }
    }

    /// Remembers whether every episode of a show that is out has been watched, for its poster's badge. Up Next
    /// finds that out about many shows in a row, so they are saved, and posters drawn again, together.
    public func note(_ show: MediaItem, isFinished: Bool) {
        waitingNotes.removeAll { $0.show.isSameTitle(as: show) }
        guard isWatched(show) != isFinished else { return }
        waitingNotes.append((show, isFinished))
        guard waitingNotes.count == 1 else { return }
        Task {
            try? await Task.sleep(for: noteDelay)
            commit { proposed in
                var changed = false
                for note in self.waitingNotes where proposed.note(note.show, isFinished: note.isFinished) {
                    changed = true
                }
                self.waitingNotes = []
                return changed
            }
        }
    }

    public func record(media: MediaItem, videoID: String, subtitle: String?, update: PlaybackProgressUpdate) {
        commit { proposed in
            proposed.record(
                media: media, videoID: videoID, subtitle: subtitle,
                elapsed: update.elapsed, duration: update.duration, ended: update.ended)
        }
    }

    public func flush() async {
        while let pendingSave { _ = await pendingSave.task.value }
    }

    public func mergeTrakt(
        _ entries: [TraktWatchedEntry], pending: [TraktHistoryChange],
        shouldApply: @escaping @MainActor () -> Bool = { true }
    ) async -> Bool {
        await importHistory(shouldApply: shouldApply) {
            $0.mergeTrakt(entries, pending: pending)
        }
    }

    public func replaceTraktHistory(
        for media: MediaItem, with entries: [TraktWatchedEntry], pending: [TraktHistoryChange],
        shouldApply: @escaping @MainActor () -> Bool = { true }
    ) async -> Bool {
        await commit { proposed in
            guard shouldApply() else { return false }
            proposed.replaceTraktHistory(for: media, with: entries, pending: pending)
            return true
        }.value
    }

    public func mergeSimkl(
        _ entries: [TraktWatchedEntry], pending: [TraktHistoryChange],
        shouldApply: @escaping @MainActor () -> Bool
    ) async -> Bool {
        await importHistory(shouldApply: shouldApply) {
            $0.mergeSimkl(entries, pending: pending)
        }
    }

    /// Adds the history from a backup. Returns whether it was saved.
    public func restore(_ backup: WatchProgress) async -> Bool {
        await importHistory(shouldApply: { true }) { $0.merge(backup) }
    }

    public func export() throws -> Data {
        guard writable else { throw WatchProgressError.unreadable }
        return try WatchProgressRepository.encode(state)
    }

    public func detachTrakt() async {
        _ = await commit { proposed in
            proposed.detachTrakt()
            return true
        }.value
    }

    /// Runs bulk imports off the UI actor while retaining the same durable mutation queue.
    private func importHistory(
        shouldApply: @escaping @MainActor () -> Bool,
        change: @escaping @Sendable (inout WatchProgress) -> Void
    ) async -> Bool {
        await commitPrepared {
            guard shouldApply() else { return nil }
            let current = self.state
            let proposed = await Task.detached(priority: .utility) {
                var value = current
                change(&value)
                return value
            }.value
            return shouldApply() ? proposed : nil
        }.value
    }

    @discardableResult private func commit(_ change: @escaping @MainActor (inout WatchProgress) -> Bool)
        -> Task<Bool, Never>
    {
        commitPrepared {
            var proposed = self.state
            return change(&proposed) ? proposed : nil
        }
    }

    private func commitPrepared(_ prepare: @escaping @MainActor () async -> WatchProgress?)
        -> Task<Bool, Never>
    {
        guard writable else {
            error = WatchProgressError.unreadable.localizedDescription
            return Task { false }
        }
        let previous = pendingSave?.task
        let id = UUID()
        let task = Task<Bool, Never> {
            // Each change starts from the preceding successful commit, not a stale UI snapshot.
            _ = await previous?.value
            // A change queued while loading must not overwrite a file that turned out unreadable.
            guard self.writable else {
                self.error = WatchProgressError.unreadable.localizedDescription
                if self.pendingSave?.id == id { self.pendingSave = nil }
                return false
            }
            var success = false
            if let proposed = await prepare() {
                do {
                    try await self.writer.save(proposed)
                    // Commits run one at a time, so the index compared here is the one being replaced.
                    let committed = proposed, previous = self.statusIndex
                    let (summary, indexChanged) = await Task.detached(priority: .utility) {
                        let summary = WatchProgressSummary(committed)
                        return (summary, summary.index != previous)
                    }.value
                    self.state = proposed
                    self.publish(summary, indexChanged: indexChanged)
                    success = true
                } catch { self.error = error.localizedDescription }
            }
            if self.pendingSave?.id == id { self.pendingSave = nil }
            return success
        }
        pendingSave = (id, task)
        return task
    }
}
