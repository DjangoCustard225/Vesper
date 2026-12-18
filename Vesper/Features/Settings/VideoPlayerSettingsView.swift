import SwiftUI
import VesperCore

struct VideoPlayerSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker("Preferred player", selection: $store.preferredPlayer) {
                    ForEach(store.availablePlayers) { Text($0.title).tag($0) }
                }
                NavigationLink("Intro Skipping") { IntroSkippingSettingsView() }
            }
            Section {
                Toggle("Show all external players", isOn: $store.showAllExternalPlayers)
            } footer: {
                Text("Enable if using Vesper in LiveContainer.")
            }
            Section {
                Toggle("Hold for 2×", isOn: gestureBinding(\.holdFor2x))
                Toggle("Brightness swipe (left side)", isOn: gestureBinding(\.brightnessSwipe))
                Toggle("Volume swipe (right side)", isOn: gestureBinding(\.volumeSwipe))
            } header: {
                // Room above, so the heading doesn't sit right under the note before it.
                Text("Gestures").padding(.top, 12)
            }
        }.appScrollEdges().navigationTitle("Video Player").navigationBarTitleDisplayMode(.inline)
            .onAppear { store.refreshPlayers() }
    }

    private func gestureBinding(_ keyPath: WritableKeyPath<PlayerGesturePreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.playerGestures[keyPath: keyPath] },
            set: { store.playerGestures[keyPath: keyPath] = $0 })
    }
}

private struct IntroSkippingSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Show Skip Intro and Recap", isOn: $store.showSkipIntro)
            } footer: {
                Text(
                    "Timings come from IntroDB. They also bring up the next episode when the credits start, and point out a scene after a movie's credits."
                )
            }
        }.appScrollEdges().navigationTitle("Intro Skipping").navigationBarTitleDisplayMode(.inline)
    }
}
