@preconcurrency import CoreSpotlight
import UniformTypeIdentifiers
import VesperCore

/// Puts library and Continue Watching titles in Spotlight. The index stays on this device.
@MainActor enum SpotlightIndex {
    private static let domain = "app.vesper.titles"

    /// Changes whenever the indexed titles might have changed.
    static func revision(_ store: AppStore) -> String {
        "\(store.libraryRevision)|" + store.continueWatching.map(\.media.key).joined(separator: ",")
    }

    /// The stored title a Spotlight result names.
    static func item(for key: String, store: AppStore) -> MediaItem? {
        store.library.items.first { $0.key == key }
            ?? store.watchProgress.records.first { $0.media.key == key }?.media
    }

    static func update(_ store: AppStore) async {
        // Library edits often come in bursts; index once they settle.
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        await store.waitUntilLoaded()
        var seen = Set<String>()
        let titles = (store.continueWatching.map(\.media) + store.library.items).filter {
            seen.insert($0.key).inserted
        }
        let items = titles.map { title in
            let attributes = CSSearchableItemAttributeSet(contentType: .movie)
            attributes.title = title.name
            attributes.contentDescription = [title.type == "series" ? "TV Show" : "Movie", title.releaseInfo]
                .compactMap { $0 }.joined(separator: " · ")
            return CSSearchableItem(
                uniqueIdentifier: title.key, domainIdentifier: domain, attributeSet: attributes)
        }
        let index = CSSearchableIndex.default()
        try? await index.deleteSearchableItems(withDomainIdentifiers: [domain])
        guard !items.isEmpty, !Task.isCancelled else { return }
        try? await index.indexSearchableItems(items)
    }
}
