import SwiftUI
import VesperCore

struct SearchView: View {
    @Environment(AppStore.self) private var store
    @State private var query: String
    @State private var model = SearchController()
    @State private var home = SearchHomeModel()
    @State private var searched: ContentRequestID<String>?
    /// The search field has been tapped.
    @State private var searching = false
    @State private var filter = "all"
    @State private var recent = AppPreferenceStorage.recentSearches()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selectedDetail: MediaItem?

    /// `initialQuery` is searched for straight away, from a Siri or Shortcuts request.
    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var searchKey: ContentRequestID<String> {
        ContentRequestID(input: trimmed, context: store.contentContext)
    }

    private var filtered: [MediaItem] { model.items.filter { filter == "all" || $0.type == filter } }

    var body: some View {
        ScrollView { searchResults }
            .scrollDismissesKeyboard(.interactively)
            .appBackground().navigationTitle("Search").toolbarTitleDisplayMode(.inlineLarge)
            .searchable(
                text: $query, isPresented: $searching,
                // On a phone iOS would otherwise hide the field until the page is pulled down.
                placement: sizeClass == .compact ? .navigationBarDrawer(displayMode: .always) : .automatic,
                prompt: "Shows and Movies"
            )
            .textInputAutocapitalization(.words).autocorrectionDisabled()
            .onChange(of: recent) { _, recent in AppPreferenceStorage.save(recent) }
            .navigationDestination(item: $selectedDetail) {
                DetailView(item: $0)
            }
            // Not tied to the page being on screen, so results are still there, and still arriving,
            // on the way back from a title or another tab.
            .onChange(of: searchKey, initial: true) { _, key in
                guard searched != key else { return }
                searched = key
                filter = "all"
                Task { await model.search(trimmed, using: providers(for: trimmed)) }
            }
    }

    /// TMDB or an add-on with a search catalog. Without either, say so instead of failing every search.
    private var canSearch: Bool {
        store.tmdbCredential != nil
            || store.enabledAddons.contains { $0.manifest.catalogs.contains { $0.supports("search") } }
    }

    private var searchResults: some View {
        VStack(spacing: 24) {
            if !canSearch {
                ContentUnavailableView(
                    "Search isn’t set up", systemImage: "magnifyingglass",
                    description: Text("Connect TMDB in Settings, or install an add-on that can search."))
            } else if trimmed.isEmpty, searching, !recent.items.isEmpty {
                RecentSearchesList(recent: $recent, open: open)
            } else if trimmed.isEmpty {
                if store.tmdbCredential != nil { SearchHome(model: home) }
            } else {
                // Only worth choosing between when there is some of each.
                if Set(model.items.map(\.type)).isSuperset(of: ["movie", "series"]) {
                    MediaTypePicker(selection: $filter)
                }
                if model.loading || (filtered.isEmpty && model.searchingProviders) {
                    if filtered.isEmpty { SkeletonGrid() } else { ProgressView().padding(.vertical, 20) }
                }
                if !filtered.isEmpty {
                    MediaGrid(
                        items: filtered, onNearEnd: requestNextPage,
                        onSelect: { item in
                            open(item)
                        }
                    )
                    // The top results are the likeliest to be opened.
                    .preparesTitlePages(Array(filtered.prefix(4)))
                }
                if !model.loading && !model.searchingProviders && filtered.isEmpty && !model.hasMore {
                    ContentUnavailableView.search(text: trimmed)
                }
                if model.loadingMore { ProgressView() }
                if model.hasMore && !model.loading && !model.loadingMore && model.pageError == nil {
                    AutoPaginationTrigger(load: requestNextPage).id("\(searchKey):\(model.page):\(filter)")
                }
                if let pageError = model.pageError {
                    ErrorNotice(message: pageError) { Task { await model.loadMore() } }
                }
                ForEach(model.failures, id: \.self) {
                    ErrorNotice(message: $0) {
                        Task { await model.search(trimmed, using: providers(for: trimmed), debounce: .zero) }
                    }
                }
            }
        }.padding(20).frame(maxWidth: 1100).frame(maxWidth: .infinity)
    }

    private func providers(for term: String) -> SearchProviders {
        let catalogs = store.enabledAddons.flatMap { addon in
            addon.manifest.catalogs.filter {
                $0.supports("search")
                    && $0.canRequest(with: $0.defaultExtras.merging(["search": term]) { _, new in new })
            }.map { (addon, $0) }
        }
        let tmdb: (@MainActor @Sendable (String, Int) async throws -> TMDBPage)?
        if store.tmdbCredential != nil {
            tmdb = { [store] query, page in try await store.tmdbSearch(query, page: page) }
        } else {
            tmdb = nil
        }
        let addons = catalogs.map { addon, catalog in
            SearchAddonProvider(name: addon.manifest.name) { [client = store.client] query in
                try await client.catalog(
                    addon, catalog, extras: catalog.defaultExtras.merging(["search": query]) { _, new in new }
                )
            }
        }
        return SearchProviders(tmdb: tmdb, addons: addons)
    }

    private func open(_ item: MediaItem) {
        recent.add(item)
        selectedDetail = item
        guard item.genres == nil else { return }
        Task {
            guard let details = try? await store.enrichedMetadata(for: item),
                let genre = details.applying(to: item).genres?.first
            else { return }
            recent.note(genre: genre, for: item)
        }
    }

    private func requestNextPage() {
        guard model.hasMore, !model.loading, !model.loadingMore, model.pageError == nil else { return }
        Task { await model.loadMore() }
    }
}
