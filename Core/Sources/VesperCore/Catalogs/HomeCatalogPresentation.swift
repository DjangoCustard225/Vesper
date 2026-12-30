import Foundation

public struct HomeCatalogRow: Identifiable, Sendable {
    public let catalog: HomeCatalog
    public let title: String
    public let items: [MediaItem]
    public let error: String?
    public let isLoading: Bool
    public let isUnavailable: Bool
    public var id: String { catalog.id }
}

/// An immutable projection built when feed data or preferences change, never for scroll positions.
public struct HomeCatalogPresentation: Sendable {
    public let catalogs: [HomeCatalog]
    public let availableCatalogs: [HomeCatalog]
    public let rows: [HomeCatalogRow]
    public let prefetchRows: [ArtworkPrefetchWindow.Row]
    public let heroItems: [MediaItem]

    public init(
        addons: [InstalledAddon], tmdbConfigured: Bool, preferences: CatalogPreferences,
        feeds: [CatalogFeed], tmdbFeeds: [TMDBFeed], settledCatalogIDs: Set<String>,
        isLoading: Bool, heroID: String
    ) {
        catalogs = preferences.ordered(
            HomeCatalog.catalogs(addons: addons, includeTMDB: true)
                + preferences.groups.map(HomeCatalog.combined))
        availableCatalogs = catalogs.filter {
            switch $0 {
            case .combined: true
            case .tmdb: tmdbConfigured
            case .addon(let feed): feed.addon.isEnabled
            }
        }
        let sources = Sources(
            feeds: feeds, tmdbFeeds: tmdbConfigured ? tmdbFeeds : [], available: availableCatalogs,
            settled: settledCatalogIDs)
        // The whole lists for now, so a row that gives titles to rows above it can refill from further
        // down. `distinct` trims them to the shelf's length.
        let whole = availableCatalogs.map {
            sources.row(for: $0, title: preferences.title(for: $0), isLoading: isLoading)
        }
        let visible = whole.filter { preferences.isVisible($0.catalog) }
        let visibleIDs = Set(visible.map(\.id))
        // The hero can use a catalog that is hidden from the rows.
        let heroCatalogs = whole.filter { visibleIDs.contains($0.id) || $0.id == heroID }.map {
            HeroCatalog(id: $0.id, items: Array($0.items.prefix(Self.shelfLength)), isLoading: $0.isLoading)
        }
        heroItems = HeroCatalogSelection.items(preferredID: heroID, catalogs: heroCatalogs)
        rows = Self.distinct(visible, after: heroItems)
        prefetchRows = rows.map { .init(id: $0.id, items: $0.items) }
    }

    /// What each catalog has loaded, by the ID its row goes by.
    private struct Sources {
        private var items: [String: [MediaItem]] = [:]
        private var errors: [String: String] = [:]
        private let available: Set<String>
        private let settled: Set<String>

        init(
            feeds: [CatalogFeed], tmdbFeeds: [TMDBFeed], available: [HomeCatalog], settled: Set<String>
        ) {
            self.settled = settled
            self.available = Set(
                available.compactMap { if case .combined = $0 { nil } else { $0.id } })
            for feed in feeds {
                items["addon:" + feed.id] = feed.items
                errors["addon:" + feed.id] = feed.error
            }
            for feed in tmdbFeeds {
                items["tmdb:" + feed.id] = feed.items
                errors["tmdb:" + feed.id] = feed.error
            }
        }

        func row(for catalog: HomeCatalog, title: String, isLoading: Bool) -> HomeCatalogRow {
            let members: [String]
            let titles: [MediaItem]
            if case .combined(let group) = catalog {
                members = group.members.filter(available.contains)
                // Shown once all of them are in, as taking turns would otherwise move titles about.
                let isComplete = members.allSatisfy(settled.contains)
                titles = isComplete ? CombinedCatalog.alternating(members.map { items[$0] ?? [] }) : []
            } else {
                members = [catalog.id]
                titles = MediaIdentity.unique(items[catalog.id] ?? [])
            }
            let failures = members.compactMap { errors[$0] }
            return HomeCatalogRow(
                catalog: catalog, title: title, items: titles,
                error: failures.isEmpty ? nil : failures.joined(separator: "\n"),
                isLoading: isLoading && !members.allSatisfy(settled.contains),
                isUnavailable: members.isEmpty)
        }
    }

    static let shelfLength = 20
    /// A row never drops below this many titles to avoid repeats; short lists keep every title.
    static let minimumDistinctLength = 10

    /// Titles appear once on the page where a row has enough to spare: rows leave out what the
    /// hero and the rows above already show.
    static func distinct(_ rows: [HomeCatalogRow], after heroItems: [MediaItem]) -> [HomeCatalogRow] {
        var shown = Set<String>()
        for item in heroItems { shown.formUnion(MediaIdentity.aliases(item)) }
        return rows.map { row in
            let aliases = row.items.map(MediaIdentity.aliases)
            var keep = aliases.indices.filter { shown.isDisjoint(with: aliases[$0]) }
            let wanted = min(minimumDistinctLength, row.items.count)
            if keep.count < wanted {
                // Too few new titles: bring back the earliest repeats, in their original places.
                let kept = Set(keep)
                keep += aliases.indices.filter { !kept.contains($0) }.prefix(wanted - keep.count)
                keep.sort()
            }
            let indices = keep.prefix(shelfLength)
            for index in indices { shown.formUnion(aliases[index]) }
            return row.trimmed(to: indices.map { row.items[$0] })
        }
    }
}

extension HomeCatalogRow {
    fileprivate func trimmed(to items: [MediaItem]) -> HomeCatalogRow {
        HomeCatalogRow(
            catalog: catalog, title: title, items: items, error: error, isLoading: isLoading,
            isUnavailable: isUnavailable)
    }
}
