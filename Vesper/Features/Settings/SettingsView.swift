import SwiftUI
import VesperCore

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    /// Shows "Settings" as a large heading in the list itself, for the iPad's side-by-side layout,
    /// whose list column only takes a small title in its bar.
    var headingInList = false

    var body: some View {
        Form {
            if headingInList {
                Section {
                } header: {
                    Text("Settings").font(.largeTitle.bold()).foregroundStyle(.white)
                        .textCase(nil).accessibilityAddTraits(.isHeader)
                        .padding(.leading, -16).padding(.bottom, 4)
                }
            }
            Section("Preferences") {
                NavigationLink {
                    HomeSettingsView()
                } label: {
                    Label("Home", systemImage: "house")
                }
                NavigationLink {
                    VideoPlayerSettingsView()
                } label: {
                    Label("Video Player", systemImage: "play.rectangle")
                }
                NavigationLink {
                    DownloadsSettingsView()
                } label: {
                    Label("Downloads", systemImage: "arrow.down.circle")
                }
                NavigationLink {
                    TrackingSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "Tracking", systemImage: "checkmark.circle",
                        status: store.activeTrackingService.title)
                }
            }
            Section("Connections") {
                NavigationLink {
                    SubDLSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "SubDL", systemImage: "captions.bubble",
                        status: store.subdlConfigured ? "Connected" : "Not connected")
                }
                NavigationLink {
                    UsenetSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "Usenet", systemImage: "network",
                        status: UsenetService.shared.provider == nil ? "Not connected" : "Connected")
                }
                NavigationLink {
                    AddonsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "Add-ons", systemImage: "puzzlepiece.extension",
                        status: "\(store.enabledAddons.count) enabled")
                }
                NavigationLink {
                    TMDBSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "TMDB", systemImage: "film",
                        status: store.tmdbCredential == nil ? "Not connected" : "Connected")
                }
                NavigationLink {
                    TVDBSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "TVDB", systemImage: "tv",
                        status: store.tvdbCredentials == nil ? "Not connected" : "Connected")
                }
                NavigationLink {
                    MDBListSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "MDBList", systemImage: "star.leadinghalf.filled",
                        status: store.mdblistKey == nil ? "Not connected" : "Connected")
                }
                NavigationLink {
                    FanartSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "fanart.tv", systemImage: "photo.on.rectangle",
                        status: store.fanartKey == nil ? "Not connected" : "Connected")
                }

            }
            Section {
                NavigationLink {
                    DataSettingsView()
                } label: {
                    Label("Data", systemImage: "externaldrive")
                }
                NavigationLink {
                    AppAboutView()
                } label: {
                    Label("About", systemImage: "info.circle")
                }
            }
        }.appScrollEdges().navigationTitle("Settings")
            .toolbar(headingInList ? .hidden : .visible, for: .navigationBar)
    }

}

struct SettingsConnectionLabel: View {
    let title: String
    let systemImage: String
    let status: String

    var body: some View {
        LabeledContent {
            Text(status).foregroundStyle(.secondary)
        } label: {
            // White like the plain rows' icons, including in the iPad list, whose tint is grey.
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage).foregroundStyle(.white)
            }
        }
    }
}

struct TrackingSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                Picker(
                    "Active service",
                    selection: Binding(
                        get: { store.activeTrackingService },
                        set: { store.activeTrackingService = $0 }
                    )
                ) {
                    ForEach(TrackingService.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Accounts") {
                NavigationLink {
                    TraktSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "Trakt", systemImage: "checkmark.circle",
                        status: traktStatus)
                }
                NavigationLink {
                    SimklSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "SIMKL", systemImage: "checkmark.circle",
                        status: simklStatus)
                }
            }
        }
        .appScrollEdges()
        .navigationTitle("Tracking").navigationBarTitleDisplayMode(.inline)
    }

    private var traktStatus: String {
        if store.trakt.isAuthorizing { return "Connecting…" }
        if store.trakt.needsReconnect { return "Sign in again" }
        guard store.trakt.isConnected else { return "Not connected" }
        if store.trakt.isSyncing { return "Syncing…" }
        return store.activeTrackingService == .trakt ? "Active" : "Connected"
    }

    private var simklStatus: String {
        if store.simkl.isAuthorizing { return "Connecting…" }
        if store.simkl.needsReconnect { return "Sign in again" }
        guard store.simkl.isConnected else { return "Not connected" }
        if store.simkl.isSyncing { return "Syncing…" }
        if store.simkl.error != nil { return "Needs attention" }
        return store.activeTrackingService == .simkl ? "Active" : "Connected"
    }
}
