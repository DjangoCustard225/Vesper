import SwiftUI
import VesperCore

extension AppStore {
    /// The next aired, unwatched episode after a show's latest watched one. Discover and the widgets share it.
    func upNextItem(for seed: UpNext.Seed) async throws -> UpNextFeedController.Item? {
        let (metadata, _) = await metadata(for: seed.media)
        let details = hasMetadata(for: metadata) ? try await enrichedMetadata(for: metadata) : nil
        let media = details?.applying(to: metadata) ?? metadata
        let next = try await nextEpisode(
            for: media, after: seed.episode, knownEpisodes: media.videos ?? [], details: details)
        if let next {
            history.note(media, isFinished: false)
            return UpNextFeedController.Item(media: media, episode: next)
        }
        // Nothing comes after it. Unless an earlier one was skipped, that is all of the show.
        if !isWatched(media),
            try await firstUnwatchedEpisode(of: media, knownEpisodes: media.videos ?? [], details: details)
                == nil
        {
            history.note(media, isFinished: true)
        }
        return nil
    }
}

struct HomeUpNext: View {
    @Environment(AppStore.self) private var store
    @State private var feed = UpNextFeedController()
    /// What the feed has, taken over with an animation: the row comes in after the others, and they make
    /// room for it.
    @State private var items: [UpNextFeedController.Item] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: Selection?
    @State private var router = DownloadPlaybackRouter()
    /// The page a card's pop-up or the player asked to open.
    @State private var page: AppPage?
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
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Up Next").sectionHeading().padding(.horizontal, 20)
                    UpNextShelf(items: items) { item in
                        router.route(
                            media: item.media, video: VideoSelection(episode: item.episode), store: store
                        ) {
                            selection = Selection(media: item.media, episode: item.episode)
                        }
                    } viewDetails: {
                        page = .title($0)
                    }
                }
                .transition(.opacity)
            }
        }
        .onChange(of: feed.items) { _, found in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { items = found }
        }
        .task(id: request) {
            await feed.load(request.seeds, context: request.metadata + request.addons.uuidString) { seed in
                try await store.upNextItem(for: seed)
            }
        }
        .onDisappear { feed.cancel() }
        .downloadedPlayback(router, showPage: { page = $0 })
        .navigationDestination(item: $page) { $0.view }
        .sheet(item: $selection) { item in
            StreamPickerView(media: item.media, video: VideoSelection(episode: item.episode)) { page = $0 }
                .presentationDragIndicator(.visible)
        }
    }
}

private struct UpNextShelf: View {
    let items: [UpNextFeedController.Item]
    let play: (UpNextFeedController.Item) -> Void
    let viewDetails: (MediaItem) -> Void
    @State private var prefetch = ArtworkPrefetchState()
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
        let artwork = artworkItems
        ScrollView(.horizontal) {
            LazyHStack(spacing: 14) {
                ForEach(items) { item in
                    UpNextCard(item: item, play: { play(item) }, viewDetails: viewDetails)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            cardWidth = $0
                        }
                        .onAppear { prefetch.visibility(true, key: item.media.key, items: artwork) }
                        .onDisappear { prefetch.visibility(false, key: item.media.key, items: artwork) }
                }
            }.scrollTargetLayout()
        }.snapsToCards(margin: 20, stride: cardWidth + 14).scrollIndicators(.hidden).appScrollEdges()
            .onScrollVisibilityChange(threshold: 0.01) { prefetch.isVisible = $0 }
            .modifier(CardShelfPrefetch(prefetch: prefetch, artwork: artwork, titles: items.map(\.media)))
            .onDisappear { prefetch.reset() }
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
        }.buttonStyle(.menuCard).pointerLift()
            .accessibilityLabel(
                "Play \(item.media.name), \(isNew ? "new episode, " : "")\(item.episode.label)"
            )
            .overlay(alignment: .bottomTrailing) {
                PlaybackCardOptions(name: item.media.name) { TitlePreviewMenu { previewActions } }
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
            }
    }

    private var hasOverview: Bool {
        guard let overview = item.episode.overview else { return false }
        return !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var previewActions: [TitlePreviewAction] {
        var actions = [TitlePreviewAction(title: "Play Episode", systemImage: "play", perform: play)]
        if hasOverview {
            actions.append(
                TitlePreviewAction(title: "Episode Description", systemImage: "text.alignleft") {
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
        actions.append(.toggleLibrary(item.media, store: store))
        actions.append(
            TitlePreviewAction(title: "Remove from Up Next", systemImage: "minus.circle") {
                store.removeFromUpNext(item.media)
            })
        return actions
    }
}
