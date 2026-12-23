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
                    "Skip Intro and Recap", detail: "Show Skip and Up Next buttons",
                    isOn: $store.showSkipIntro)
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
