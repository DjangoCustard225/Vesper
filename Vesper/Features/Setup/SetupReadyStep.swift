import SwiftUI
import VesperCore

/// The last page: what is connected, and what can wait.
struct SetupReadyStep: View {
    @Environment(AppStore.self) private var store
    let finish: () -> Void

    private var sources: [String] {
        store.enabledAddons.map(\.manifest.name) + (UsenetService.shared.provider == nil ? [] : ["Usenet"])
    }

    private var tracking: String? {
        store.trakt.isConnected ? "Trakt" : store.simkl.isConnected ? "SIMKL" : nil
    }

    var body: some View {
        SetupPage(
            symbol: "sparkles.tv", title: "You’re all set",
            message: sources.isEmpty
                ? "Have a look around. Add a source in Settings when you want to watch something."
                : "Pick a title and press Play.",
            button: "Start Exploring", action: finish
        ) {
            Section {
                SetupRow(
                    title: "Movies and shows", detail: "Discover, search and artwork", symbol: "film",
                    done: store.tmdbCredential != nil)
                SetupRow(
                    title: "Sources", detail: sources.isEmpty ? "None yet" : sources.formatted(),
                    symbol: "play.tv", done: !sources.isEmpty)
                SetupRow(
                    title: "Tracking", detail: tracking ?? "On this device", symbol: "checkmark.circle",
                    done: tracking != nil)
            } footer: {
                Text(
                    "Settings also has online subtitles, IMDb and Rotten Tomatoes scores, and downloads for watching offline."
                )
            }
        }
    }
}
