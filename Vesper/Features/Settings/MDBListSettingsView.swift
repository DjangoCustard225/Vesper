import SwiftUI

struct MDBListSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        APIKeySettingsView(
            title: "MDBList",
            about: "IMDb, Rotten Tomatoes and Letterboxd scores for every title.",
            symbol: "star.fill", isConnected: store.mdblistKey != nil,
            fields: [APIKeyField(website: URL(string: "https://mdblist.com/preferences/")!)],
            saved: { store.mdblistKey.map { [$0] } ?? [] },
            save: { try await store.saveMDBListKey($0[0]) }, remove: remove)
    }

    private var remove: (@MainActor @Sendable () async throws -> Void)? {
        guard store.mdblistKey != nil else { return nil }
        return { [store] in try store.removeMDBListKey() }
    }
}
