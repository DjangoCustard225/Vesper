import SwiftUI

struct HomeSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                NavigationLink {
                    FeaturedTitlesSettingsView()
                } label: {
                    LabeledContent("Featured Titles", value: store.heroCatalogTitle ?? "Unavailable")
                }
            } footer: {
                Text("The large titles at the top of Discover.")
            }
            Section {
                SettingsToggle(
                    "Continue Watching", detail: "Pick up where you left off",
                    isOn: $store.showContinueWatching)
                NavigationLink("Catalogs") { CatalogSettingsView() }
            } header: {
                Text("Rows")
            } footer: {
                Text("Choose and arrange the rows in Discover.")
            }
        }.appScrollEdges().navigationTitle("Discover").navigationBarTitleDisplayMode(.inline)
    }
}
