import SwiftUI

struct SubDLSettingsView: View {
    @AppStorage("subdlLanguage") private var language =
        Locale.current.language.languageCode?.identifier ?? "en"
    @Environment(AppStore.self) private var store

    var body: some View {
        APIKeySettingsView(
            title: "SubDL", about: "Find subtitles while you watch.",
            symbol: "captions.bubble.fill", isConnected: store.subdlConfigured,
            fields: [APIKeyField(website: URL(string: "https://subdl.com/panel/api")!)],
            saved: { try SecureStorage.load(.subdlAPIKey).map { [$0] } ?? [] },
            save: { try await store.saveSubDLKey($0[0]) }, remove: remove
        ) {
            Section {
                LanguagePicker("Search In", selection: $language)
            }
        }
    }

    private var remove: (@MainActor @Sendable () async throws -> Void)? {
        guard store.subdlConfigured else { return nil }
        return { [store] in try store.removeSubDLKey() }
    }
}
