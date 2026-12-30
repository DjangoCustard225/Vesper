import UIKit
import VesperCore
import WidgetKit

/// Writes Continue Watching, Up Next, Library and the first Home catalogs to the shared container and
/// reloads the widgets. Artwork is saved as small JPEGs because widgets can't load images from the network.
@MainActor
final class WidgetPublisher {
    static let shared = WidgetPublisher()

    private var scheduled: Task<Void, Never>?
    /// When the scheduled publish runs; nil once it has started or none is waiting.
    private var scheduledFire: ContinuousClock.Instant?
    /// The publish in progress. Each one waits for the one before.
    private var running: Task<Void, Never>?
    /// What the widgets show now, and whether all of its artwork is saved.
    private var published: WidgetShelf?
    private var artworkComplete = false
    private let upNextFeed = UpNextFeedController()
    private var upNextRequest: UpNextRequest?
    /// Logos and title-free backdrops by title, found with these metadata settings.
    private var looks: [String: WidgetLook] = [:]
    private var looksRevision: String?

    private struct UpNextRequest {
        let seeds: [UpNext.Seed]
        let context: String
        let loaded: Date

        func matches(_ other: UpNextRequest) -> Bool {
            // New episodes air without any local change, so the feed is refreshed every few hours.
            seeds == other.seeds && context == other.context
                && other.loaded.timeIntervalSince(loaded) < 6 * 3600
        }
    }

    private init() {}

    @discardableResult
    func schedule(store: AppStore, delay: Duration = .seconds(2)) -> Task<Void, Never> {
        scheduled?.cancel()
        let fire = ContinuousClock.now + delay
        scheduledFire = fire
        let task = Task { [weak store] in
            try? await Task.sleep(until: fire)
            guard !Task.isCancelled else { return }
            self.scheduledFire = nil
            guard let store else { return }
            await self.publish(store: store, refreshUpNext: false)
        }
        scheduled = task
        return task
    }

    /// For playback checkpoints, which arrive every 15 seconds. With Vesper on screen nobody sees the
    /// widgets, and leaving the app publishes at once. While a video goes on in Picture in Picture they
    /// refresh at most once a minute, as a publish already waiting is kept.
    func scheduleProgress(store: AppStore) {
        guard scheduledFire == nil, UIApplication.shared.applicationState != .active else { return }
        schedule(store: store, delay: .seconds(60))
    }

    /// Publishes now. A background refresh passes `refreshUpNext` to look for newly aired episodes.
    func publish(store: AppStore, refreshUpNext: Bool) async {
        // One at a time: two publishes at once could each delete artwork the other just saved.
        let previous = running
        let task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await self.write(store: store, refreshUpNext: refreshUpNext)
        }
        running = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Saves the titles at once, then again when Up Next and artwork have loaded. Waiting for those
    /// first left the widgets empty whenever Vesper was closed before everything had downloaded.
    private func write(store: AppStore, refreshUpNext: Bool) async {
        guard let directory = SharedContainer.shelfDirectory else { return }
        // Publishing before saved data is read would empty the widgets.
        await store.waitUntilLoaded()
        guard !Task.isCancelled else { return }
        let previous: WidgetShelf
        if let published {
            previous = published
        } else {
            previous = await Task.detached(priority: .utility) { WidgetShelf.load() }.value
        }

        if looksRevision == nil {
            looks = WidgetLook.saved(in: previous)
            looksRevision = store.metadataConfigurationRevision
        }

        var contents = WidgetShelfContents(store: store, upNext: nil, previous: previous, looks: looks)
        guard await save(contents.shelf) else { return }
        let loaded = await upNextItems(store: store, force: refreshUpNext)
        // Offline, the episodes already shown are kept.
        let upNext = loaded.isEmpty && !store.downloads.networkAvailable ? nil : loaded
        guard !Task.isCancelled else { return }
        await loadLooks(
            store.continueWatching.prefix(WidgetShelfContents.continueWatchingLimit).map(\.media)
                + loaded.map(\.media), store: store)
        guard !Task.isCancelled else { return }
        contents = WidgetShelfContents(store: store, upNext: upNext, previous: previous, looks: looks)
        guard await save(contents.shelf), !artworkComplete else { return }

        // File work runs off the main actor.
        let jobs = contents.artwork
        let missing = await Task.detached(priority: .utility) {
            jobs.values.filter {
                !FileManager.default.fileExists(atPath: directory.appending(path: $0.file).path)
            }
        }.value
        let saved = await Self.download(missing, into: directory)
        if saved > 0 { reload() }
        guard !Task.isCancelled else { return }
        // Artwork that failed to load is retried on the next publish.
        artworkComplete = saved == missing.count
        // Offline, Up Next is carried over from the last shelf, with pictures that have no job here.
        let carried = contents.shelf.upNext.flatMap { [$0.backdropImage, $0.posterImage, $0.logoImage] }
        let keep = Set(jobs.keys).union(carried.compactMap { $0 }).union([WidgetShelf.fileName])
        await Task.detached(priority: .utility) {
            // Remove artwork no longer shown, and files from older versions.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            where !keep.contains(name) {
                try? FileManager.default.removeItem(at: directory.appending(path: name))
            }
        }.value
    }

    /// Finds the logo and title-free backdrop of each title that has none yet.
    private func loadLooks(_ titles: [MediaItem], store: AppStore) async {
        let revision = store.metadataConfigurationRevision
        if looksRevision != revision {
            looks = [:]
            looksRevision = revision
        }
        let missing = titles.filter { looks[$0.key] == nil }
        await ConcurrentWork.run(
            missing, limit: 3, operation: { try? await store.enrichedMetadata(for: $0) }
        ) { index, details in
            // One that couldn't be loaded is asked for again on the next publish.
            guard let details, revision == store.metadataConfigurationRevision else { return }
            looks[missing[index].key] = WidgetLook(
                logoURL: details.titleLogoURL, backdropURL: details.textlessBackdropURL)
        }
    }

    /// Saves the shelf and reloads the widgets when it changed. False when it couldn't be saved.
    private func save(_ shelf: WidgetShelf) async -> Bool {
        guard shelf != published else { return true }
        let saved = await Task.detached(priority: .utility) { (try? shelf.save()) != nil }.value
        guard saved else { return false }
        published = shelf
        artworkComplete = false
        reload()
        return !Task.isCancelled
    }

    private func reload() {
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }

    private func upNextItems(store: AppStore, force: Bool) async -> [UpNextFeedController.Item] {
        let request = UpNextRequest(
            seeds: UpNext.first(WidgetShelfContents.upNextLimit, of: store.upNextSeeds),
            context: store.metadataConfigurationRevision + store.addonRevision.uuidString, loaded: .now)
        if !force, let upNextRequest, upNextRequest.matches(request) { return upNextFeed.items }
        await upNextFeed.load(request.seeds, context: request.context) { seed in
            try await store.upNextItem(for: seed)
        }
        if !Task.isCancelled, store.downloads.networkAvailable { upNextRequest = request }
        return upNextFeed.items
    }

    /// Returns how many were saved.
    private nonisolated static func download(_ jobs: [WidgetArtworkJob], into directory: URL) async -> Int {
        await withTaskGroup(of: Bool.self) { group in
            var next = 0
            var saved = 0
            // A few at a time, so a large first publish doesn't crowd out the app's own artwork.
            while next < min(4, jobs.count) {
                let job = jobs[next]
                group.addTask { await fetch(job, into: directory) }
                next += 1
            }
            for await succeeded in group {
                if succeeded { saved += 1 }
                if next < jobs.count, !Task.isCancelled {
                    let job = jobs[next]
                    group.addTask { await fetch(job, into: directory) }
                    next += 1
                }
            }
            return saved
        }
    }

    private nonisolated static func fetch(_ job: WidgetArtworkJob, into directory: URL) async -> Bool {
        guard
            let image = try? await ArtworkPipeline.shared.image(
                for: job.url, size: job.size, priority: .prefetch),
            let data = job.isTransparent ? image.pngData() : image.jpegData(compressionQuality: 0.8)
        else { return false }
        return (try? data.write(to: directory.appending(path: job.file), options: .atomic)) != nil
    }
}
