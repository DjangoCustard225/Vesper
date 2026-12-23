import SwiftUI
import VesperCore

/// Settings, arranged by what someone wants to do rather than by which service does it.
struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(PlaybackLanguagePreferences.audioKey) private var audioLanguage = ""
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
            SettingsAttention()
            Section {
                row("Sources", "puzzlepiece.extension", sources) { SourcesSettingsView() }
                row("Player", "play.rectangle", store.preferredPlayer.title) { VideoPlayerSettingsView() }
                row("Audio & Subtitles", "captions.bubble", LanguagePicker.name(audioLanguage)) {
                    AudioSubtitleSettingsView()
                }
                row("Downloads", "arrow.down.circle", downloads) { DownloadsSettingsView() }
            }
            Section {
                row("Home", "house") { HomeSettingsView() }
                row("Tracking", "checkmark.circle", tracking) { TrackingSettingsView() }
                row("Movie & Show Info", "film") { InformationSettingsView() }
            }
            Section {
                row("Backup & Storage", "externaldrive") { DataSettingsView() }
                row("About", "info.circle", AppAboutView.version) { AppAboutView() }
            }
        }.appScrollEdges().navigationTitle("Settings")
            .toolbar(headingInList ? .hidden : .visible, for: .navigationBar)
    }

    private func row(
        _ title: String, _ symbol: String, _ value: String? = nil, @ViewBuilder page: () -> some View
    ) -> some View {
        NavigationLink(destination: page) { SettingsRow(title: title, symbol: symbol, value: value) }
    }

    // MARK: - How things are set

    private var sources: String {
        let names =
            store.enabledAddons.map(\.manifest.name)
            + (UsenetService.shared.provider == nil ? [] : ["Usenet"])
        return names.count == 1 ? names[0] : names.isEmpty ? "None" : String(names.count)
    }

    private var downloads: String? {
        let used = store.downloads.usedBytes
        return used > 0 ? used.formatted(.byteCount(style: .file)) : nil
    }

    private var tracking: String {
        switch store.activeTrackingService {
        case .trakt where store.trakt.isConnected: "Trakt"
        case .simkl where store.simkl.isConnected: "SIMKL"
        default: "Off"
        }
    }
}

/// What needs the person's attention, at the top of Settings only while something does.
private struct SettingsAttention: View {
    @Environment(AppStore.self) private var store

    private var needsSource: Bool { !store.hasStreamingAddon && UsenetService.shared.provider == nil }

    var body: some View {
        if needsSource || store.trakt.needsReconnect || store.simkl.needsReconnect {
            Section {
                if needsSource {
                    NavigationLink {
                        SourcesSettingsView()
                    } label: {
                        SettingsRow(
                            title: "Add a Source", symbol: "exclamationmark.triangle",
                            detail: "Needed before you can watch")
                    }
                }
                if store.trakt.needsReconnect {
                    NavigationLink {
                        TraktSettingsView()
                    } label: {
                        SettingsRow(
                            title: "Sign In to Trakt Again", symbol: "exclamationmark.triangle",
                            detail: "Syncing has stopped")
                    }
                }
                if store.simkl.needsReconnect {
                    NavigationLink {
                        SimklSettingsView()
                    } label: {
                        SettingsRow(
                            title: "Sign In to SIMKL Again", symbol: "exclamationmark.triangle",
                            detail: "Syncing has stopped")
                    }
                }
            }
        }
    }
}
