import Foundation
import Observation
import VesperCore

/// What a genre's page shows. The rows load side by side and fill in as they arrive.
@MainActor @Observable
final class GenreModel {
    struct Shelf: Identifiable, Equatable {
        let row: GenreRow
        /// Nil until they have loaded.
        var items: [MediaItem]?
        var failed = false
        var id: String { row.id }
    }

    private(set) var shelves: [Shelf] = []
    private(set) var isLoading = false
    /// Nothing at all could be loaded.
    private(set) var failed = false
    /// Something is missing, so it is asked for again once the network is back. Changes only as a load
    /// ends: the page loads again when it does, so clearing it at the start of one would go in circles.
    private(set) var needsRetry = false
    @ObservationIgnored private var latestLoad: UUID?
    @ObservationIgnored private var revision: UUID?

    func load(_ genre: BrowseGenre, from store: AppStore) async {
        if revision != store.tmdbRevision {
            revision = store.tmdbRevision
            failed = false
            needsRetry = false
            shelves = genre.rows(on: Date()).map { Shelf(row: $0) }
        }
        // Coming back to the page keeps what it has. Only what failed, or was cut short by leaving, is
        // asked for again.
        let waiting = shelves.filter { $0.items == nil }.map(\.row)
        guard !waiting.isEmpty else { return }
        let id = UUID()
        latestLoad = id
        isLoading = true
        defer { if latestLoad == id { isLoading = false } }
        for index in shelves.indices { shelves[index].failed = false }
        await ConcurrentWork.run(
            waiting, limit: 4,
            operation: { row in
                try? await store.titles(matching: row.filter).filter { $0.poster != nil }
            }
        ) { index, titles in fill(waiting[index], with: titles) }
        guard !Task.isCancelled else { return }
        needsRetry = shelves.contains { $0.failed }
        failed = needsRetry && !shelves.contains { $0.items != nil }
    }

    /// A row with only a few titles isn't worth its place. One that couldn't be loaded keeps it.
    private func fill(_ row: GenreRow, with titles: [MediaItem]?) {
        guard let index = shelves.firstIndex(where: { $0.id == row.id }) else { return }
        guard let titles else {
            shelves[index].failed = true
            return
        }
        if titles.count < 4 {
            shelves.remove(at: index)
        } else {
            shelves[index].items = Array(titles.prefix(row.isRanked ? 10 : 20))
        }
    }
}
