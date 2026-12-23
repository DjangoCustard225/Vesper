import Foundation

/// The last few titles opened from search, newest first.
public struct RecentSearches: Codable, Equatable, Sendable {
    private static let limit = 12
    public private(set) var items: [MediaItem] = []

    public init() {}

    /// Moves a title to the front, keeping only what the list shows.
    public mutating func add(_ item: MediaItem) {
        let known = items.first { $0.isSameTitle(as: item) }
        var kept = MediaItem(id: item.id, type: item.type, name: item.name, poster: item.poster)
        kept.imdbID = item.imdbID
        kept.tmdbID = item.tmdbID
        kept.releaseInfo = item.releaseInfo
        kept.genres = (item.genres ?? known?.genres).map { Array($0.prefix(1)) }
        items = Array(([kept] + items.filter { !$0.isSameTitle(as: item) }).prefix(Self.limit))
    }

    /// Search results don't say a title's genre; its own page does, a moment later.
    public mutating func note(genre: String, for item: MediaItem) {
        for index in items.indices where items[index].key == item.key { items[index].genres = [genre] }
    }

    public mutating func remove(_ item: MediaItem) { items.removeAll { $0.key == item.key } }
}
