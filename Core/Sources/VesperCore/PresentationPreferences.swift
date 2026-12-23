import Foundation

struct HeroCatalog: Sendable {
    let id: String
    let items: [MediaItem]
    var isLoading = false
}

public enum HeroCatalogSelection {
    public static let automaticID = "automatic"

    /// A handful of titles, so each one feels chosen.
    static let pageLimit = 8

    /// The chosen catalog's titles, or else the first catalog's that has any. Nothing while the catalog
    /// that should supply them is still loading, so another's titles don't show first and get swapped out.
    static func items(preferredID: String, catalogs: [HeroCatalog]) -> [MediaItem] {
        let candidates =
            catalogs.filter { $0.id == preferredID } + catalogs.filter { $0.id != preferredID }
        guard let catalog = candidates.first(where: { !$0.items.isEmpty || $0.isLoading }) else { return [] }
        return Array(MediaIdentity.unique(catalog.items).prefix(pageLimit))
    }
}

public struct CatalogPagination {
    public let items: [MediaItem]
    public let hasMore: Bool

    public init(
        existing: [MediaItem], incoming: [MediaItem], providerHasMore: Bool, allowEmptyPages: Bool = false
    ) {
        let previous = MediaIdentity.unique(existing)
        let previousCount = previous.count
        items = MediaIdentity.unique(previous + incoming)
        hasMore = providerHasMore && (items.count > previousCount || (allowEmptyPages && incoming.isEmpty))
    }
}
