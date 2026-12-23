import SwiftUI

struct TVDBSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        APIKeySettingsView(
            title: "TVDB", about: "Extra season and episode details for TV shows.", symbol: "tv.fill",
            isConnected: store.tvdbCredentials != nil,
            fields: [
                APIKeyField(website: URL(string: "https://thetvdb.com/dashboard/account/apikeys")!),
                APIKeyField(
                    title: "Subscriber PIN", prompt: "Only if your key needs one", optional: true,
                    website: URL(string: "https://thetvdb.com/subscribe")!),
            ],
            saved: { store.tvdbCredentials.map { [$0.apiKey, $0.pin ?? ""] } ?? [] },
            save: { try await store.saveTVDBCredentials(apiKey: $0[0], pin: $0[1]) }, remove: remove)
    }

    private var remove: (@MainActor @Sendable () async throws -> Void)? {
        guard store.tvdbCredentials != nil else { return nil }
        return { [store] in try store.removeTVDBCredentials() }
    }
}
