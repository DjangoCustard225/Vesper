import SwiftUI
import VesperCore

/// Saved and downloaded titles. It is also the whole app while the device is offline (`offlineOnly`).
struct LibraryView: View {
    @Environment(AppStore.self) private var store
    @State private var filter = "all"
    @State private var selectedDownload: MediaItem?
    @State private var page: AppPage?
    @State private var titles = LibraryTitles()
    @State private var showingDownloads = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var offlineOnly = false
    var goOnline: (() -> Void)? = nil

    private var offline: Bool { offlineOnly || !store.downloads.networkAvailable }

    private var records: [DownloadRecord] {
        offlineOnly ? store.downloads.completed : store.downloads.records
    }

    /// What the grid's titles are built from: saved titles, each download's title, whether it has
    /// finished, and its saved artwork. Progress and messages are left out, as they change constantly.
    private var titlesKey: Int {
        var hasher = Hasher()
        hasher.combine(offlineOnly)
        hasher.combine(store.libraryRevision)
        for record in records {
            hasher.combine(record.id)
            hasher.combine(record.phase == .completed)
            hasher.combine(record.media.poster)
            hasher.combine(record.artwork)
        }
        hasher.combine(store.downloads.disk.artwork)
        return hasher.finalize()
    }

    private var allItems: [MediaItem] {
        let records = records
        let downloads = TitleIndex(records, media: \.media)
        return LibraryDownloadPresentation.titles(
            saved: store.library.items, downloads: records, offlineOnly: offlineOnly
        ).map { item in
            guard let record = downloads.first(matching: item),
                let poster = store.downloads.localArtwork(item.poster ?? record.media.poster, record: record)
            else { return item }
            var local = item
            local.poster = poster.absoluteString
            return local
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Content type", selection: $filter) {
                Label("All", systemImage: "square.grid.2x2").tag("all")
                Label("Movies", systemImage: "film").tag("movie")
                Label("Shows", systemImage: "tv").tag("series")
            }
            .pickerStyle(.inline)
        } label: {
            // Filled in while only movies or shows are listed.
            Label(
                "Filter",
                systemImage: filter == "all"
                    ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityValue(filter == "movie" ? "Movies" : filter == "series" ? "Shows" : "All")
    }

    var body: some View {
        // Downloads save their progress every few seconds; the titles are only rebuilt when they change.
        let allItems = titles.items(for: titlesKey) { allItems }
        let items = filter == "all" ? allItems : allItems.filter { $0.type == filter }
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if allItems.isEmpty {
                    emptyLibrary.padding(.top, 70)
                } else if items.isEmpty {
                    ContentUnavailableView(
                        filter == "movie" ? "No movies yet" : "No shows yet", systemImage: "rectangle.stack"
                    )
                    .padding(.top, 70)
                } else {
                    grid(items)
                }
            }
            .padding(20).frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: items.map(\.key))
        }
        .measuresScrolling("Library")
        .appBackground().navigationTitle(offlineOnly ? "Downloaded" : "Library")
        .navigationDestination(item: $page) { $0.view }
        .navigationDestination(isPresented: $showingDownloads) { DownloadsView() }
        .toolbar {
            if !offlineOnly {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingDownloads = true
                    } label: {
                        DownloadsSymbol()
                    }
                    .accessibilityLabel("Downloads")
                }
            }
            if offlineOnly, store.downloads.networkAvailable, let goOnline {
                ToolbarItem(placement: .topBarTrailing) { Button("Go Online", action: goOnline) }
            }
            // Also offered while a filter is on, so it can always be turned off again.
            if !allItems.isEmpty || filter != "all" {
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
        }
        .sheet(item: $selectedDownload) { item in
            DownloadTitleSheet(media: item, completedOnly: offlineOnly) { page = $0 }
        }
    }

    private var emptyLibrary: some View {
        ContentUnavailableView(
            offlineOnly ? "No downloaded videos" : "Make it a movie night",
            systemImage: offlineOnly ? "arrow.down.circle" : "bookmark",
            description: Text(
                offlineOnly
                    ? "Your completed downloads appear here." : "Save a movie or show to see it here."))
    }

    private func grid(_ items: [MediaItem]) -> some View {
        MediaGrid(
            items: items, onSelect: open, onViewDetails: offline ? { page = .title($0) } : nil,
            showsDownloadProgress: !offlineOnly
        )
        .equatable()
    }

    /// Offline, only what is saved can be opened. Otherwise a title always opens its own page, which
    /// plays the download too.
    private func open(_ item: MediaItem) {
        if offline, records.contains(where: { $0.media.isSameTitle(as: item) }) {
            selectedDownload = item
        } else {
            page = .title(item)
        }
    }
}

/// The Library grid's last titles and what they were built from.
@MainActor private final class LibraryTitles {
    private var key: Int?
    private var items: [MediaItem] = []

    func items(for key: Int, build: () -> [MediaItem]) -> [MediaItem] {
        if key != self.key {
            items = build()
            self.key = key
        }
        return items
    }
}
