import SwiftUI
import VesperCore

struct RelatedTitlesView: View {
    @Environment(AppStore.self) private var store
    let details: MetadataEnrichment
    @State private var model = CatalogController()
    @State private var loadedRequest: String?

    private var requestKey: String {
        "\(details.mediaType):\(details.tmdbID ?? 0):\(store.tmdbRevision)"
    }

    /// The loaded titles, or until they arrive, those readied with the page.
    private var shown: [MediaItem] {
        model.items.isEmpty ? (store.rememberedRelated(details) ?? []) : model.items
    }

    var body: some View {
        let shown = shown
        VStack(alignment: .leading, spacing: 0) {
            if !shown.isEmpty || model.loading || model.error != nil {
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink {
                        AllRelatedTitlesView(details: details)
                    } label: {
                        CatalogHeading(title: "Related")
                    }
                    .buttonStyle(.card).padding(.horizontal, Design.pageMargin).accessibilityHint(
                        "Shows all related titles")
                    if !shown.isEmpty || model.loading {
                        LoadingSwap(isLoading: shown.isEmpty) {
                            PosterShelf(items: Array(shown.prefix(20)), horizontalPadding: Design.pageMargin)
                        } placeholder: {
                            SkeletonShelf(showsTitle: false, horizontalPadding: Design.pageMargin)
                        }
                    }
                    if let error = model.error {
                        ErrorNotice(message: error) {
                            Task { await model.loadMore() }
                        }.padding(.horizontal, Design.pageMargin)
                    }
                }.padding(.horizontal, -Design.pageMargin)
            }
        }
        .task(id: requestKey) {
            if loadedRequest == requestKey {
                if model.items.isEmpty, model.error == nil { await model.loadMore() }
                return
            }
            loadedRequest = requestKey
            await model.load(store.relatedSource(details))
        }
        .onChange(of: store.cacheChanges) { _, change in model.refresh(cacheIDs: change.ids) }
        .onDisappear { model.cancel() }
    }
}

/// Every related title, page by page. It loads its own: the row on the title page stops loading once
/// this page covers it.
private struct AllRelatedTitlesView: View {
    @Environment(AppStore.self) private var store
    let details: MetadataEnrichment
    @State private var model = CatalogController()
    @State private var loadedRevision: UUID?

    var body: some View {
        ScrollView { CatalogContentView(model: model, emptyTitle: "No related titles") }
            .appBackground().measuresScrolling("Related")
            .navigationTitle("Related").toolbar(.visible, for: .navigationBar)
            .task(id: store.tmdbRevision) {
                if loadedRevision == store.tmdbRevision {
                    if model.items.isEmpty, model.error == nil { await model.loadMore() }
                    return
                }
                loadedRevision = store.tmdbRevision
                await model.load(store.relatedSource(details))
            }
            .onChange(of: store.cacheChanges) { _, change in model.refresh(cacheIDs: change.ids) }
            .onDisappear { model.cancel() }
    }
}
