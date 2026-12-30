import Foundation
import Observation

public struct CatalogFeed: Identifiable, Sendable {
    public let addon: InstalledAddon
    public let catalog: AddonCatalog
    public fileprivate(set) var items: [MediaItem] = []
    public fileprivate(set) var error: String?

    public var id: String { addon.id + ":" + catalog.type + ":" + catalog.id }

    public init(addon: InstalledAddon, catalog: AddonCatalog) {
        self.addon = addon
        self.catalog = catalog
    }
}

public struct TMDBFeed: Identifiable, Sendable {
    public let catalog: TMDBCatalog
    public fileprivate(set) var items: [MediaItem] = []
    public fileprivate(set) var error: String?

    public var id: String { catalog.id }

    public init(catalog: TMDBCatalog) { self.catalog = catalog }
}

/// Describes a home shelf independently of its position in the two feed collections.
public enum HomeCatalog: Sendable {
    case addon(CatalogFeed)
    case tmdb(TMDBCatalog)
    case combined(CombinedCatalog)
}

/// Owns home-feed requests, incremental delivery, and cache revalidation.
/// Failed refreshes retain previously loaded artwork; superseded requests cannot mutate new feeds.
@MainActor @Observable
public final class HomeFeedController {
    /// Read along with `presentationRevision`, which says when to look again. A list changing under Home
    /// would otherwise redraw it once for each catalog that arrives.
    @ObservationIgnored public private(set) var feeds: [CatalogFeed] = []
    @ObservationIgnored public private(set) var tmdbFeeds: [TMDBFeed] = []
    public private(set) var isLoading = false
    @ObservationIgnored public private(set) var settledCatalogIDs: Set<String> = []
    public private(set) var presentationRevision = UUID() {
        didSet {
            announced = .now
            announcement?.cancel()
            announcement = nil
        }
    }
    @ObservationIgnored private var announced = ContinuousClock.now
    @ObservationIgnored private var announcement: Task<Void, Never>?
    private static let gathering = Duration.milliseconds(120)

    private enum Target: Hashable, Sendable {
        case addon(String)
        case tmdb(TMDBCatalog)

        init?(_ catalog: HomeCatalog) {
            switch catalog {
            case .addon(let feed): self = .addon(feed.id)
            case .tmdb(let value): self = .tmdb(value)
            case .combined: return nil
            }
        }
    }

    private struct Job: Sendable {
        let target: Target
        let source: ContentSource

        func fetch() async -> Result<ContentPage, Error> {
            do { return .success(try await source.fetch(source.initialCursor)) } catch {
                return .failure(error)
            }
        }
    }

    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var revalidation: Task<Void, Never>?
    @ObservationIgnored private var jobs: [Job] = []
    @ObservationIgnored private var completed: Set<Target> = []
    @ObservationIgnored private var cacheIDs: [Target: String] = [:]
    @ObservationIgnored private var pendingUpdates: Set<String> = []

    public init() {}

    public func cancel() {
        generation = UUID()
        request?.cancel()
        request = nil
        revalidation?.cancel()
        revalidation = nil
        pendingUpdates = []
        jobs = []
        cacheIDs = [:]
        completed = []
        settledCatalogIDs = []
        isLoading = false
        presentationRevision = UUID()
    }

    /// Fetches the catalogs' first pages, several at once. With `preservingUnchanged`, catalogs asked for
    /// in the same way as last time keep what they have.
    public func load(
        catalogs: [HomeCatalog], preservingUnchanged: Bool = false, source: (HomeCatalog) -> ContentSource?
    ) async {
        let previous = Loaded(feeds: feeds, tmdbFeeds: tmdbFeeds, cacheIDs: cacheIDs, completed: completed)
        cancel()
        let current = generation
        feeds = []
        tmdbFeeds = []
        for catalog in Self.loadable(catalogs) {
            guard let target = Target(catalog), let source = source(catalog) else { continue }
            jobs.append(Job(target: target, source: source))
            addFeed(for: catalog, target: target, cacheID: source.initialCacheID, previous: previous)
        }

        let jobs = jobs.filter { !preservingUnchanged || !completed.contains($0.target) }
        isLoading = !jobs.isEmpty
        presentationRevision = UUID()
        let task = Task {
            await ConcurrentWork.run(jobs, operation: { await $0.fetch() }) { index, result in
                guard self.generation == current, !Task.isCancelled else { return }
                self.apply(result, to: jobs[index].target, reportsFailure: true)
            }
        }
        request = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard generation == current else { return }
        request = nil
        isLoading = false
        presentationRevision = UUID()
        if !Task.isCancelled { drainUpdates() }
    }

    /// What was there before a new load.
    private struct Loaded {
        let feeds: [CatalogFeed]
        let tmdbFeeds: [TMDBFeed]
        let cacheIDs: [Target: String]
        let completed: Set<Target>
    }

    /// Each catalog once, without those of turned off add-ons. Combined ones are made from the others.
    private static func loadable(_ catalogs: [HomeCatalog]) -> [HomeCatalog] {
        var seen = Set<String>()
        return catalogs.filter { catalog in
            guard seen.insert(catalog.id).inserted else { return false }
            switch catalog {
            case .combined: return false
            case .addon(let feed): return feed.addon.isEnabled
            case .tmdb: return true
            }
        }
    }

    /// Adds a catalog's feed, starting from what it had if it is asked for in the same way.
    private func addFeed(for catalog: HomeCatalog, target: Target, cacheID: String?, previous: Loaded) {
        let isSameRequest = previous.cacheIDs[target] == cacheID
        if isSameRequest, previous.completed.contains(target) {
            completed.insert(target)
            settledCatalogIDs.insert(catalog.id)
        }
        cacheIDs[target] = cacheID
        switch catalog {
        case .addon(var feed):
            let old = isSameRequest ? previous.feeds.first { $0.id == feed.id } : nil
            feed.items = old?.items ?? []
            feed.error = old?.error
            feeds.append(feed)
        case .tmdb(let value):
            let old = isSameRequest ? previous.tmdbFeeds.first { $0.catalog == value } : nil
            var feed = TMDBFeed(catalog: value)
            feed.items = old?.items ?? []
            feed.error = old?.error
            tmdbFeeds.append(feed)
        case .combined:
            break
        }
    }

    /// Coalesces updates arriving during initial loading or an existing revalidation.
    public func refresh(cacheIDs: Set<String>) {
        pendingUpdates.formUnion(cacheIDs)
        drainUpdates()
    }

    func flushUpdates() async {
        while let revalidation { await revalidation.value }
    }

    private func drainUpdates() {
        guard !isLoading, revalidation == nil, !pendingUpdates.isEmpty else { return }
        let changed = pendingUpdates
        pendingUpdates = []
        let affected = jobs.filter { job in
            cacheIDs[job.target].map { changed.contains($0) } ?? false
        }
        guard !affected.isEmpty else { return }
        let current = generation
        revalidation = Task {
            await ConcurrentWork.run(affected, operation: { await $0.fetch() }) { index, result in
                guard self.generation == current, !Task.isCancelled else { return }
                self.apply(result, to: affected[index].target, reportsFailure: false)
            }
            guard self.generation == current else { return }
            if self.announcement != nil { self.presentationRevision = UUID() }
            self.revalidation = nil
            self.drainUpdates()
        }
    }

    private func apply(_ result: Result<ContentPage, Error>, to target: Target, reportsFailure: Bool) {
        let items: [MediaItem]?
        let failure: String?
        switch result {
        case .success(let page):
            completed.insert(target)
            if let cacheID = page.cacheID { cacheIDs[target] = cacheID }
            items = page.items
            failure = nil
        case .failure(let error):
            guard reportsFailure, !(error is CancellationError) else { return }
            items = nil
            failure = error.localizedDescription
        }
        switch target {
        case .tmdb(let catalog):
            settledCatalogIDs.insert("tmdb:" + catalog.id)
            guard let index = tmdbFeeds.firstIndex(where: { $0.catalog == catalog }) else { return }
            if let items { tmdbFeeds[index].items = items }
            tmdbFeeds[index].error = failure
        case .addon(let id):
            settledCatalogIDs.insert("addon:" + id)
            guard let index = feeds.firstIndex(where: { $0.id == id }) else { return }
            if let items { feeds[index].items = items }
            feeds[index].error = failure
        }
        announce()
    }

    /// Shows what arrived: at once after a quiet moment, and together with whatever else comes in just
    /// after it. Home's rows are worked out as a whole each time.
    private func announce() {
        let waited = ContinuousClock.now - announced
        guard waited < Self.gathering else {
            presentationRevision = UUID()
            return
        }
        guard announcement == nil else { return }
        announcement = Task {
            try? await Task.sleep(for: Self.gathering - waited)
            if !Task.isCancelled { presentationRevision = UUID() }
        }
    }
}
