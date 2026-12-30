import SwiftUI
import VesperCore

/// Settings, arranged by what someone wants to do rather than by which service does it.
struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(PlaybackLanguagePreferences.audioKey) private var audioLanguage = ""
    /// The page open beside the list, on an iPad. Nil on a phone, where pages are pushed instead.
    var selection: Binding<SettingsPage?>? = nil

    var body: some View {
        Group {
            if let selection {
                List(selection: selection) {
                    // The narrow column only takes a small title in its bar.
                    Section {
                    } header: {
                        Text("Settings").font(.largeTitle.bold()).foregroundStyle(.white)
                            .textCase(nil).accessibilityAddTraits(.isHeader)
                            .padding(.leading, -16).padding(.bottom, 4)
                    }
                    rows
                }
                .listStyle(.insetGrouped)
            } else {
                Form { rows }
            }
        }.measuresScrolling("Settings").appScrollEdges().navigationTitle("Settings")
            .toolbar(selection == nil ? .visible : .hidden, for: .navigationBar)
    }

    @ViewBuilder private var rows: some View {
        SettingsAttention(choosesInList: selection != nil)
        Section {
            row("Sources", "puzzlepiece.extension", sources, page: .sources)
            row("Player", "play.rectangle", store.preferredPlayer.title, page: .player)
            row(
                "Audio & Subtitles", "captions.bubble", LanguagePicker.name(audioLanguage),
                page: .audioAndSubtitles)
            row("Downloads", "arrow.down.circle", downloads, page: .downloads)
        }
        Section {
            row("Discover", "sparkles.tv", page: .home)
            row("Tracking", "checkmark.circle", tracking, page: .tracking)
            row("Movie & Show Info", "film", page: .information)
        }
        Section {
            row("Backup & Storage", "externaldrive", page: .data)
            row("About", "info.circle", AppAboutView.version, page: .about)
        }
    }

    private func row(
        _ title: String, _ symbol: String, _ value: String? = nil, page: SettingsPage
    ) -> some View {
        SettingsLink(page: page, choosesInList: selection != nil) {
            SettingsRow(title: title, symbol: symbol, value: value)
        }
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
    let choosesInList: Bool

    private var needsSource: Bool { !store.hasStreamingAddon && UsenetService.shared.provider == nil }

    var body: some View {
        if needsSource || store.trakt.needsReconnect || store.simkl.needsReconnect {
            Section {
                if needsSource {
                    SettingsLink(page: .sources, choosesInList: choosesInList) {
                        SettingsRow(
                            title: "Add a Source", symbol: "exclamationmark.triangle",
                            detail: "Needed before you can watch")
                    }
                }
                if store.trakt.needsReconnect {
                    SettingsLink(page: .tracking, choosesInList: choosesInList) {
                        SettingsRow(
                            title: "Sign In to Trakt Again", symbol: "exclamationmark.triangle",
                            detail: "Syncing has stopped")
                    }
                }
                if store.simkl.needsReconnect {
                    SettingsLink(page: .tracking, choosesInList: choosesInList) {
                        SettingsRow(
                            title: "Sign In to SIMKL Again", symbol: "exclamationmark.triangle",
                            detail: "Syncing has stopped")
                    }
                }
            }
        }
    }
}
