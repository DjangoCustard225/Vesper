import SwiftUI
import VesperCore

struct VideoPlayerSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Playback") {
                SettingsToggle(
                    "Remember Source", detail: "Resume with the same source",
                    isOn: $store.remembersSource)
                SettingsToggle(
                    "Remember Release Group", detail: "Same group for the next episode",
                    isOn: $store.remembersReleaseGroup)
                SettingsToggle(
                    "Skip Intro and Recap", detail: "Show a button to skip them",
                    isOn: $store.showSkipIntro)
            }
            Section {
                Picker("Streaming Cache", selection: $store.streamingCache) {
                    ForEach(StreamingCache.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text(store.streamingCache.detail)
            }
            Section("Gestures") {
                SettingsToggle(
                    "Hold for 2× Speed", detail: "Touch and hold the video", isOn: gesture(\.holdFor2x))
                SettingsToggle(
                    "Brightness", detail: "Swipe on the left side",
                    isOn: gesture(\.brightnessSwipe))
                SettingsToggle(
                    "Volume", detail: "Swipe on the right side", isOn: gesture(\.volumeSwipe))
            }
            Section("Default Player") {
                Picker("Open Videos In", selection: $store.preferredPlayer) {
                    ForEach(store.availablePlayers) { Text($0.title).tag($0) }
                }
                SettingsToggle(
                    "Show All Players", detail: "Only needed in LiveContainer",
                    isOn: $store.showAllExternalPlayers)
            }
        }.appScrollEdges().navigationTitle("Player").navigationBarTitleDisplayMode(.inline)
            .onAppear { store.refreshPlayers() }
    }

    private func gesture(_ keyPath: WritableKeyPath<PlayerGesturePreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.playerGestures[keyPath: keyPath] },
            set: { store.playerGestures[keyPath: keyPath] = $0 })
    }
}

extension StreamingCache {
    fileprivate var title: String {
        switch self {
        case .automatic: "Auto"
        case .limited: "Limited"
        case .legacy: "Legacy"
        }
    }

    fileprivate var detail: String {
        switch self {
        case .automatic: "The whole video ahead on Wi-Fi, keeping 5 GB free"
        case .limited: "About 5 minutes ahead, up to 1 GB"
        case .legacy: "About 40 seconds ahead"
        }
    }
}
