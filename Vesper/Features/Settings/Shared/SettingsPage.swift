import SwiftUI

/// A page listed in Settings.
enum SettingsPage: Hashable {
    case sources, player, audioAndSubtitles, downloads, home, tracking, information, data, about

    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .sources: SourcesSettingsView()
        case .player: VideoPlayerSettingsView()
        case .audioAndSubtitles: AudioSubtitleSettingsView()
        case .downloads: DownloadsSettingsView()
        case .home: HomeSettingsView()
        case .tracking: TrackingSettingsView()
        case .information: InformationSettingsView()
        case .data: DataSettingsView()
        case .about: AppAboutView()
        }
    }
}

/// Opens a settings page: pushed on a phone, or chosen in the list beside the page on an iPad.
struct SettingsLink<Label: View>: View {
    let page: SettingsPage
    let choosesInList: Bool
    @ViewBuilder var label: Label

    var body: some View {
        if choosesInList {
            NavigationLink(value: page) { label }
        } else {
            NavigationLink {
                page.view
            } label: {
                label
            }
        }
    }
}
