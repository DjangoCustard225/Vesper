import SwiftUI

/// Accounts that remember what has been watched, and which of them is in use.
struct TrackingSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            SettingsIntro(
                title: "Tracking",
                text:
                    "Sync what you’ve watched across your devices.",
                symbol: "checkmark")
            Section("Accounts") {
                NavigationLink {
                    TraktSettingsView()
                } label: {
                    SettingsRow(title: "Trakt", symbol: "checkmark.circle", value: traktStatus)
                }
                NavigationLink {
                    SimklSettingsView()
                } label: {
                    SettingsRow(
                        title: "SIMKL", symbol: "checkmark.circle", value: simklStatus)
                }
            }
            if store.trakt.isConnected || store.simkl.isConnected {
                Section {
                    Picker(
                        "Track With",
                        selection: Binding(
                            get: { store.activeTrackingService }, set: { store.activeTrackingService = $0 })
                    ) {
                        ForEach(TrackingService.allCases) {
                            Text($0 == .none ? "This device only" : $0.title).tag($0)
                        }
                    }
                } footer: {
                    Text("Vesper uses one account at a time.")
                }
            }
        }
        .appScrollEdges().navigationTitle("Tracking").navigationBarTitleDisplayMode(.inline)
    }

    private var traktStatus: String {
        if store.trakt.isAuthorizing { return "Connecting…" }
        if store.trakt.needsReconnect { return "Sign in again" }
        guard store.trakt.isConnected else { return "Not connected" }
        if store.trakt.isSyncing { return "Syncing…" }
        return store.activeTrackingService == .trakt ? "In use" : "Connected"
    }

    private var simklStatus: String {
        if store.simkl.isAuthorizing { return "Connecting…" }
        if store.simkl.needsReconnect { return "Sign in again" }
        guard store.simkl.isConnected else { return "Not connected" }
        if store.simkl.isSyncing { return "Syncing…" }
        if store.simkl.error != nil { return "Needs attention" }
        return store.activeTrackingService == .simkl ? "In use" : "Connected"
    }
}
