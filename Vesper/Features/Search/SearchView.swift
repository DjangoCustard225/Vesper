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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `initialQuery` is searched for straight away, from a Siri or Shortcuts request.
    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var searchKey: ContentRequestID<String> {
        ContentRequestID(input: trimmed, context: store.contentContext)
    }

    private var filtered: [MediaItem] {
        filter == "all" ? model.items : model.items.filter { $0.type == filter }
    }

    var body: some View {
        ScrollView { searchResults }
            .measuresScrolling("Search")
            .scrollDismissesKeyboard(.interactively)
            .appBackground().navigationTitle("Search").toolbarTitleDisplayMode(.inlineLarge)
            .searchable(
                text: $query, isPresented: $searching,
                // iOS would otherwise hide the field, on a phone until the page is pulled down and on an
                // iPad behind a second search button.
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Shows and Movies"
            )
            // On an iPad the field would cover the tab bar, with no button to leave the search.
            .searchPresentationToolbarBehavior(sizeClass == .regular ? .avoidHidingContent : .automatic)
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
            // Asked again once the network is back after failing. Results already here stay.
            .onChange(of: hasFailed ? NetworkRecovery.shared.revision : 0) { previous, revision in
                guard previous != 0, revision != 0 else { return }
                if model.pageError != nil {
                    requestNextPage(afterFailure: true)
                } else if model.items.isEmpty {
                    searchAgain()
                }
            }
    }

    private var hasFailed: Bool { model.pageError != nil || !model.failures.isEmpty }

    private func searchAgain() {
        Task { await model.search(trimmed, using: providers(for: trimmed), debounce: .zero) }
    }

    /// TMDB or an add-on with a search catalog. Without either, say so instead of failing every search.
    private var canSearch: Bool {
        store.tmdbCredential != nil
            || store.enabledAddons.contains { $0.manifest.catalogs.contains { $0.supports("search") } }
    }

    private enum Showing { case notSetUp, recent, home, results }

    private var showing: Showing {
        if !canSearch { return .notSetUp }
        guard trimmed.isEmpty else { return .results }
        return searching && !recent.items.isEmpty ? .recent : .home
    }

    /// One fades into the other, lying over each other meanwhile.
    private var searchResults: some View {
        let showing = showing
        return ZStack(alignment: .top) {
            switch showing {
            case .notSetUp:
                ContentUnavailableView(
                    "Search isn’t set up", systemImage: "magnifyingglass",
                    description: Text("Connect TMDB in Settings, or install an add-on that can search."))
            case .recent: RecentSearchesList(recent: $recent, open: open).transition(.opacity)
            case .home: if store.tmdbCredential != nil { SearchHome(model: home).transition(.opacity) }
            case .results: results.transition(.opacity)
            }
        }
        .padding(20).frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showing)
    }

    /// Also in the moment before a search has begun, so it doesn't open on "no results".
    private var isSearching: Bool { model.loading || model.searchingProviders || model.query != trimmed }

    private var results: some View {
        let filtered = filtered
        return VStack(spacing: 24) {
            // Only worth choosing between when there is some of each.
            if Set(model.items.map(\.type)).isSuperset(of: ["movie", "series"]) {
                MediaTypePicker(selection: $filter)
            }
            if model.loading, !filtered.isEmpty { ProgressView().padding(.vertical, 20) }
            LoadingSwap(isLoading: filtered.isEmpty && isSearching) {
                if !filtered.isEmpty {
                    MediaGrid(items: filtered, onNearEnd: requestNextPage, onSelect: { open($0) })
                        .equatable()
                        // The top results are the likeliest to be opened.
                        .preparesTitlePages(Array(filtered.prefix(4)))
                } else if !model.hasMore, !hasFailed {
                    ContentUnavailableView.search(text: trimmed)
                }
            } placeholder: {
                SkeletonGrid()
            }
            if model.loadingMore { ProgressView() }
            if model.hasMore && !model.loading && !model.loadingMore && model.pageError == nil {
                AutoPaginationTrigger(load: requestNextPage).id("\(searchKey):\(model.page):\(filter)")
            }
            if let pageError = model.pageError {
                ErrorNotice(message: pageError) { requestNextPage(afterFailure: true) }
            }
            ForEach(model.failures, id: \.self) { ErrorNotice(message: $0, retry: searchAgain) }
        }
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

    private func requestNextPage() { requestNextPage(afterFailure: false) }

    private func requestNextPage(afterFailure: Bool) {
        guard model.hasMore, !model.loading, !model.loadingMore, afterFailure || model.pageError == nil
        else { return }
        Task { await model.loadMore() }
    }
}
