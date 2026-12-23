import SwiftUI

/// Where titles' details, artwork and scores come from.
struct InformationSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    TMDBSettingsView()
                } label: {
                    SettingsRow(
                        title: "TMDB", symbol: "film", detail: "Titles, artwork and search",
                        value: store.tmdbCredential == nil
                            ? "Off" : store.ownTMDBCredential == nil ? "Built in" : "On")
                }
                NavigationLink {
                    TVDBSettingsView()
                } label: {
                    SettingsRow(
                        title: "TVDB", symbol: "tv", detail: "Seasons and episodes",
                        value: store.tvdbCredentials == nil ? "Off" : "On")
                }
                NavigationLink {
                    MDBListSettingsView()
                } label: {
                    SettingsRow(
                        title: "MDBList", symbol: "star.leadinghalf.filled", detail: "IMDb and other scores",
                        value: store.mdblistKey == nil ? "Off" : "On")
                }
            } footer: {
                Text("Only TMDB is needed.")
            }
        }
        .appScrollEdges().navigationTitle("Movie & Show Info").navigationBarTitleDisplayMode(.inline)
    }
}
