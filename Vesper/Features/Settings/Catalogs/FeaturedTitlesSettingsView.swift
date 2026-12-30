import SwiftUI
import VesperCore

/// Chooses the catalog behind the large titles at the top of Home.
struct FeaturedTitlesSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                Picker(
                    "Featured Titles",
                    selection: Binding(get: { store.heroCatalogID }, set: { store.setHeroCatalog($0) })
                ) {
                    option("Automatic", detail: "The first catalog in Discover")
                        .tag(HeroCatalogSelection.automaticID)
                    ForEach(store.catalogPresentation.availableCatalogs) { catalog in
                        option(store.catalogTitle(catalog), detail: catalog.providerName).tag(catalog.id)
                    }
                    if store.heroCatalogTitle == nil {
                        option("Unavailable", detail: "Discover uses the first catalog instead")
                            .tag(store.heroCatalogID)
                    }
                }
                .pickerStyle(.inline).labelsHidden()
            } footer: {
                Text("Choose where the large titles at the top of Discover come from.")
            }
        }
        .appScrollEdges().navigationTitle("Featured Titles").navigationBarTitleDisplayMode(.inline)
    }

    private func option(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
