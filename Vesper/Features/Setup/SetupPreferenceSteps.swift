import SwiftUI

/// The languages the player should pick, the same settings as in Settings → Video Player.
struct SetupLanguagesStep: View {
    let progress: Int
    let next: () -> Void
    @AppStorage(PlaybackLanguagePreferences.audioKey) private var audio = ""
    @AppStorage(PlaybackLanguagePreferences.subtitlesKey) private var subtitles = ""

    var body: some View {
        SetupPage(
            symbol: "captions.bubble", title: "Your languages",
            message: "Videos start with these when they have them. You can switch while watching.",
            progress: progress, button: "Continue", action: next
        ) {
            Section {
                LanguagePicker("Audio", selection: $audio, none: "Video’s default")
                LanguagePicker("Subtitles", selection: $subtitles, none: "Off")
            }
        }
    }
}

/// An account that remembers what's been watched, here and on other devices.
struct SetupTrackingStep: View {
    let progress: Int
    let next: () -> Void
    @Environment(AppStore.self) private var store

    private var connected: Bool { store.trakt.isConnected || store.simkl.isConnected }

    var body: some View {
        SetupPage(
            symbol: "checkmark.circle", title: "Keep track",
            message:
                "Vesper remembers where you left off on this device. Connect an account to keep your history in step everywhere.",
            progress: progress, button: connected ? "Continue" : "Skip for Now", action: next
        ) {
            Section {
                NavigationLink {
                    TraktSettingsView()
                } label: {
                    SetupRow(
                        title: "Trakt", detail: "Sync history and progress", symbol: "checkmark.circle",
                        done: store.trakt.isConnected)
                }
                NavigationLink {
                    SimklSettingsView()
                } label: {
                    SetupRow(
                        title: "SIMKL", detail: "Sync history and progress", symbol: "checkmark.circle",
                        done: store.simkl.isConnected)
                }
            }
        }
        // The first account connected here is the one to use.
        .onChange(of: store.simkl.isConnected) { _, simkl in
            if simkl, !store.trakt.isConnected { store.activeTrackingService = .simkl }
        }
        .onChange(of: store.trakt.isConnected) { _, trakt in
            if trakt, !store.simkl.isConnected { store.activeTrackingService = .trakt }
        }
    }
}
