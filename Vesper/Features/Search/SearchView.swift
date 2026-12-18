import SwiftUI
import VesperCore

struct SearchView: View {
    let onSelect: (MediaItem) -> Void
    /// Text to search for straight away, from a Siri or Shortcuts request.
    var initialQuery = ""
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var queryFocused: Bool
    @State private var didFocusSearch = false
    @State private var query = ""
    @State private var model = SearchController()
    @State private var filter = "all"
    @State private var recent = RecentSearches.load()

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var searchKey: ContentRequestID<String> {
        ContentRequestID(input: trimmed, context: store.contentContext)
    }

    private var filtered: [MediaItem] { model.items.filter { filter == "all" || $0.type == filter } }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                searchHeader
                searchResults
            }
        }.appScrollEdges().scrollDismissesKeyboard(.interactively)
            .appBackground().navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
            .task {
                guard !didFocusSearch else { return }
                didFocusSearch = true
                let initial = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if !initial.isEmpty {
                    query = initial
                    recent = RecentSearches.add(initial)
                    return
                }
                await Task.yield()
                guard !Task.isCancelled else { return }
                queryFocused = true
            }
            .task(id: searchKey) {
                await model.search(trimmed, using: providers(for: trimmed))
            }
            .onDisappear { model.cancel() }
    }

    private var searchHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Search").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 2)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search for movies and shows", text: $query)
                    .textFieldStyle(.plain).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search).focused($queryFocused)
                    .onSubmit {
                        queryFocused = false
                        if !trimmed.isEmpty { recent = RecentSearches.add(trimmed) }
                    }
            }.padding(.horizontal, 16).padding(.vertical, 14)
                .glassEffect(.regular, in: Capsule()).padding(.horizontal, 20).padding(.vertical, 10)
        }.frame(maxWidth: 1100).frame(maxWidth: .infinity)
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
            } else if trimmed.isEmpty {
                if !recent.isEmpty { recentSearches }
            } else {
                MediaTypePicker(selection: $filter)
                if model.loading || (filtered.isEmpty && model.searchingProviders) {
                    if filtered.isEmpty { SkeletonGrid() } else { ProgressView().padding(.vertical, 20) }
                }
                if !filtered.isEmpty {
                    MediaGrid(
                        items: filtered, onNearEnd: requestNextPage,
                        onSelect: { item in
                            recent = RecentSearches.add(trimmed)
                            onSelect(item)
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

    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent Searches").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Clear") {
                    Haptics.play(.light)
                    recent = RecentSearches.clear()
                }.font(.subheadline).foregroundStyle(.secondary)
            }.padding(.bottom, 6)
            ForEach(recent, id: \.self) { term in
                Button {
                    query = term
                    queryFocused = false
                    recent = RecentSearches.add(term)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(term).foregroundStyle(.primary).lineLimit(1)
                        Spacer()
                    }.padding(.vertical, 12).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Searches again")
                if term != recent.last { Divider() }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func requestNextPage() {
        guard model.hasMore, !model.loading, !model.loadingMore, model.pageError == nil else { return }
        Task { await model.loadMore() }
    }
}

/// The last few searches, newest first, kept on this device only.
enum RecentSearches {
    private static let key = "recentSearches"
    private static let limit = 8

    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    /// Moves `term` to the front, ignoring case, and returns the new list.
    @discardableResult static func add(_ term: String) -> [String] {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return load() }
        let terms = Array(
            ([term] + load().filter { $0.caseInsensitiveCompare(term) != .orderedSame }).prefix(limit))
        UserDefaults.standard.set(terms, forKey: key)
        return terms
    }

    static func clear() -> [String] {
        UserDefaults.standard.removeObject(forKey: key)
        return []
    }
}
