import SwiftUI

struct TMDBSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        APIKeySettingsView(
            title: "TMDB",
            about: "Titles, artwork, cast and search. "
                + (BuiltInKeys.tmdb == nil
                    ? "Vesper needs this to work." : "A key is built in, so your own is optional."),
            symbol: "film.fill",
            status: store.ownTMDBCredential == nil && store.tmdbCredential != nil ? "Built in" : nil,
            isConnected: store.tmdbCredential != nil,
            fields: [APIKeyField(website: URL(string: "https://www.themoviedb.org/settings/api")!)],
            saved: { store.ownTMDBCredential.map { [$0] } ?? [] },
            save: { try await store.saveTMDBCredential($0[0]) }, remove: remove)
    }

    /// Offered only when there is a built-in key to go back to.
    private var remove: (@MainActor @Sendable () async throws -> Void)? {
        guard BuiltInKeys.tmdb != nil, store.ownTMDBCredential != nil else { return nil }
        return { [store] in try store.removeTMDBCredential() }
    }
}
