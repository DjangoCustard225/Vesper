import SwiftUI
import VesperCore

/// What a card with the title laid over its art shows, kept for a while after the card has gone. A row lets
/// go of the cards far from the screen, so without this each was prepared again, and drawn twice, every
/// time it came back.
@MainActor struct CardPresentation {
    let presentation: HeroPresentation
    /// What it was made for. Nil when something was missing, so it's worth preparing again.
    private let request: String?

    private static var kept = ExpiringCache<CardPresentation>(lifetime: 1800, capacity: 60)

    /// The last one made for this title, for a card to start with.
    static func last(for item: MediaItem) -> CardPresentation? { kept.value(for: item.key) }

    /// Changes when the title's details do, on TMDB or in the settings.
    static func request(for item: MediaItem, store: AppStore) -> String {
        item.key + store.metadataConfigurationRevision
            + store.metadataRevision(for: [store.detailsCacheID(item)])
    }

    /// The next to show after `current`, or nil when that is still right.
    static func next(
        after current: CardPresentation?, for item: MediaItem, store: AppStore
    ) async -> CardPresentation? {
        let request = request(for: item, store: store)
        guard current?.request != request else { return nil }
        let presentation = await HeroPresentation.prepare(item, store: store, textlessBackdrop: true)
        guard !Task.isCancelled, request == Self.request(for: item, store: store) else { return nil }
        let next = CardPresentation(
            presentation: presentation, request: presentation.isComplete ? request : nil)
        if presentation.isComplete { kept.insert(next, for: item.key) }
        return next
    }
}
