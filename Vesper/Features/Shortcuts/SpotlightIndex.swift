@preconcurrency import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import VesperCore

/// Keeps Spotlight up to date. Apart from the app's root view, which would otherwise be looked over again
/// each time a playing video's progress is saved.
struct SpotlightUpdates: ViewModifier {
    @Environment(AppStore.self) private var store

    func body(content: Content) -> some View {
        content.task(id: SpotlightIndex.revision(store)) { await SpotlightIndex.update(store) }
    }
}

/// Puts library and Continue Watching titles in Spotlight. The index stays on this device.
@MainActor enum SpotlightIndex {
    private static let domain = "app.vesper.titles"
    /// Says what the index holds, so a launch with the same titles leaves it alone. Like the index, it
    /// isn't in device backups, so a restored device fills the index again.
    private static let record = URL.cachesDirectory.appending(path: "spotlight-indexed")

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
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let contents = ResponseCache.fingerprint(
            titles.reduce(into: build) { $0 += "\n\($1.key)|\($1.name)|\($1.releaseInfo ?? "")" })
        guard (try? String(contentsOf: record, encoding: .utf8)) != contents else { return }
        try? FileManager.default.removeItem(at: record)
        let items = titles.map { title in
            let attributes = CSSearchableItemAttributeSet(contentType: .movie)
            attributes.title = title.name
            attributes.contentDescription = [title.type == "series" ? "Show" : "Movie", title.releaseInfo]
                .compactMap { $0 }.joined(separator: " · ")
            return CSSearchableItem(
                uniqueIdentifier: title.key, domainIdentifier: domain, attributeSet: attributes)
        }
        let index = CSSearchableIndex.default()
        do {
            try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            guard !Task.isCancelled else { return }
            if !items.isEmpty { try await index.indexSearchableItems(items) }
            guard !Task.isCancelled else { return }
            try contents.write(to: record, atomically: true, encoding: .utf8)
        } catch {
            // Tried again at the next change or launch.
        }
    }
}
