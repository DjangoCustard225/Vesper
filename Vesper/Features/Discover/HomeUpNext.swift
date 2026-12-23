import SwiftUI
import VesperCore

extension AppStore {
    /// The next aired, unwatched episode after a show's latest watched one. Home and the widgets share it.
    func upNextItem(for seed: UpNext.Seed) async throws -> UpNextFeedController.Item? {
        let (metadata, _) = await metadata(for: seed.media)
        let details = hasMetadata(for: metadata) ? try await enrichedMetadata(for: metadata) : nil
        let media = details?.applying(to: metadata) ?? metadata
        guard
            let episode = try await nextEpisode(
                for: media, after: seed.episode, knownEpisodes: media.videos ?? [], details: details)
        else { return nil }
        return UpNextFeedController.Item(media: media, episode: episode)
    }
}

struct HomeUpNext: View {
    @Environment(AppStore.self) private var store
    @State private var feed = UpNextFeedController()
    @State private var selection: Selection?
    @State private var router = DownloadPlaybackRouter()
    /// The title a card's pop-up asked to open.
    @State private var detail: MediaItem?
    private struct Request: Equatable {
        let seeds: [UpNext.Seed]
        let metadata: String
        let addons: UUID
        /// New episodes air without any change here, so a Home that had grown old asks again.
        let freshness: UUID
    }

    private struct Selection: Identifiable {
        let media: MediaItem
        let episode: Episode
        var id: String { media.key + ":" + episode.id }
    }

    var body: some View {
        let request = Request(
            seeds: store.upNextSeeds,
            metadata: store.metadataConfigurationRevision, addons: store.addonRevision,
            freshness: store.homeFreshness)
        VStack(alignment: .leading, spacing: 12) {
            if !feed.items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Up Next").font(.title2.bold()).padding(.horizontal, 20)
                    UpNextShelf(items: feed.items) { item in
                        router.route(
                            media: item.media, video: VideoSelection(episode: item.episode), store: store
                        ) {
                            selection = Selection(media: item.media, episode: item.episode)
                        }
                    } viewDetails: {
                        detail = $0
                    }
                }
            }
        }
        .task(id: request) {
            await feed.load(request.seeds, context: request.metadata + request.addons.uuidString) { seed in
                try await store.upNextItem(for: seed)
            }
        }
        .onDisappear { feed.cancel() }
        .downloadedPlayback(router)
        .navigationDestination(item: $detail) { DetailView(item: $0) }
        .sheet(item: $selection) { item in
            StreamPickerView(media: item.media, video: VideoSelection(episode: item.episode))
                .presentationDragIndicator(.visible)
        }
    }
}

private struct UpNextShelf: View {
    let items: [UpNextFeedController.Item]
    let play: (UpNextFeedController.Item) -> Void
    let viewDetails: (MediaItem) -> Void
    @State private var prefetch = ArtworkPrefetchState()
    @State private var visible = false
    /// The cards' width, which follows the screen's.
    @State private var cardWidth: CGFloat = 0

    private var artworkItems: [MediaItem] {
        items.map {
            var media = $0.media
            media.poster = media.background ?? media.poster
            return media
        }
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 14) {
                ForEach(items) { item in
                    UpNextCard(item: item, play: { play(item) }, viewDetails: viewDetails)
                        .shelfScrollMotion()
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            cardWidth = $0
                        }
                        .onScrollVisibilityChange(threshold: 0.01) { active in
                            prefetch.visibility(active, key: item.media.key, items: artworkItems)
                        }
                }
            }.scrollTargetLayout()
        }.snapsToCards(margin: 20, stride: cardWidth + 14).scrollIndicators(.hidden).appScrollEdges()
            .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
            .prefetchArtwork(visible ? prefetch.urls(artworkItems) : [])
            .preparesTitlePages(visible ? prefetch.visibleItems(items.map(\.media)) : [])
            .onDisappear {
                visible = false
                prefetch.reset()
            }
    }
}

private struct UpNextCard: View {
    @Environment(AppStore.self) private var store
    let item: UpNextFeedController.Item
    let play: () -> Void
    let viewDetails: (MediaItem) -> Void
    @State private var showingDescription = false

    private var isNew: Bool { UpNext.isNewEpisode(item.episode) }

    var body: some View {
        Button(action: play) {
            HomePlaybackCard(item: item.media, subtitle: item.episode.label, isNewEpisode: isNew)
        }.buttonStyle(.plain).hoverEffect(.lift)
            .accessibilityLabel(
                "Play \(item.media.name), \(isNew ? "new episode, " : "")\(item.episode.label)"
            )
            .overlay(alignment: .bottomTrailing) {
                PlaybackCardOptions(name: item.media.name) { options }
            }
            .titlePreview(cornerRadius: 16) {
                TitlePreviewContent(
                    artwork: item.episode.thumbnail ?? item.media.background ?? item.media.poster,
                    fallbackArtwork: item.media.background ?? item.media.poster, artworkAspect: 16 / 9,
                    kicker: item.episode.label, title: item.media.name, details: [item.episode.displayTitle])
            } actions: {
                previewActions
            }
            .sheet(isPresented: $showingDescription) {
                AboutDescriptionView(
                    title: item.episode.displayTitle, description: item.episode.overview ?? ""
                )
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
    }

    private var hasOverview: Bool {
        guard let overview = item.episode.overview else { return false }
        return !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var previewActions: [TitlePreviewAction] {
        var actions = [TitlePreviewAction(title: "Play episode", systemImage: "play", perform: play)]
        if hasOverview {
            actions.append(
                TitlePreviewAction(title: "Episode description", systemImage: "text.alignleft") {
                    showingDescription = true
                })
        }
        actions.append(
            TitlePreviewAction(title: "View Details", systemImage: "info.circle") { viewDetails(item.media) })
        actions.append(
            TitlePreviewAction(title: "Mark Episode as Watched", systemImage: "checkmark.circle") {
                Haptics.play(.success)
                store.setWatched(true, for: item.media, episode: item.episode)
            })
        let saved = store.contains(item.media)
        actions.append(
            TitlePreviewAction(
                title: saved ? "Remove from Library" : "Add to Library",
                systemImage: saved ? "checkmark" : "plus"
            ) {
                Haptics.play(saved ? .light : .success)
                store.toggleLibrary(item.media)
            })
        return actions
    }

    @ViewBuilder private var options: some View {
        Button("Play episode", systemImage: "play", action: play)
        if let overview = item.episode.overview,
            !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            Button("Episode description", systemImage: "text.alignleft") { showingDescription = true }
        }
        NavigationLink {
            DetailView(item: item.media)
        } label: {
            Label("View Details", systemImage: "info.circle")
        }
        Button("Mark Episode as Watched", systemImage: "checkmark.circle") {
            Haptics.play(.success)
            store.setWatched(true, for: item.media, episode: item.episode)
        }
        Button(
            store.contains(item.media) ? "Remove from Library" : "Add to Library",
            systemImage: store.contains(item.media) ? "checkmark" : "plus"
        ) {
            Haptics.play(store.contains(item.media) ? .light : .success)
            store.toggleLibrary(item.media)
        }
    }
}
