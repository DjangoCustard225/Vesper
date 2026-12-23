import SwiftUI

struct NZBFinderSettingsView: View {
    private var service: NZBFinderService { .shared }

    var body: some View {
        APIKeySettingsView(
            title: "NZBFinder",
            about: "Finds Usenet videos without an add-on.",
            symbol: "magnifyingglass", isConnected: service.apiKey != nil,
            fields: [APIKeyField(website: URL(string: "https://nzbfinder.ws")!)],
            saved: { service.apiKey.map { [$0] } ?? [] },
            save: { try await service.save($0[0]) },
            remove: remove
        ) {
            if service.apiKey != nil {
                Section {
                    SettingsToggle(
                        "Search NZBFinder", detail: "Add its results to your sources",
                        isOn: Binding(get: { service.enabled }, set: { service.setEnabled($0) }))
                    SettingsToggle(
                        "Include Season Packs", detail: "Plays only the episode you choose",
                        isOn: Binding(
                            get: { service.includeSeasonPacks }, set: { service.setIncludeSeasonPacks($0) }))
                }
            }
        }
    }

    private var remove: (@MainActor @Sendable () async throws -> Void)? {
        guard service.apiKey != nil else { return nil }
        return { try await NZBFinderService.shared.remove() }
    }
}
