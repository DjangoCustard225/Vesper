import SwiftUI
import VesperCore

/// The same detail composition for online metadata and saved offline snapshots.
struct ContentDetailLayout<Actions: View, Content: View>: View {
    @Environment(AppStore.self) private var store
    let media: MediaItem
    let logoURL: String?
    /// A short label above the title, such as "New Season".
    var badge: String? = nil
    /// While details load, reserve the description's two lines so the page does not shift when it arrives.
    var loadingSummary = false
    /// Logos linking out to other sites, shown under the description.
    var links: TitleLinksSection? = nil
    /// False while rows the page opens with, such as a season's episodes, are still loading.
    var contentReady = true
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content
    @State private var summaryHeight: CGFloat = 140
    @State private var showingAbout = false
    @State private var resolvedArtwork = DetailArtwork()
    @State private var resolvedContext: String?
    /// The title the resolved artwork belongs to.
    @State private var resolvedTitle: String?
    /// The logo already decoded, so it is on screen the moment the page appears.
    @State private var preparedLogo: String?
    /// The page stays black until its artwork, details and first rows are in, then appears all at
    /// once, rather than filling in piece by piece.
    @State private var revealed = false
    /// Whether everything was already in memory when the page was first drawn. Decided once.
    @State private var firstDraw = FirstDraw()
    @State private var headerSettled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var titleKey: String { MediaIdentity.aliases(media).sorted().joined(separator: "|") }
    private var ready: Bool {
        let artwork = resolvedContext != nil ? resolvedArtwork : rememberedArtwork
        return (resolvedContext != nil || rememberedArtwork != nil) && !loadingSummary && contentReady
            && (preparedLogo == (logoURL ?? "") || logoInMemory)
            && (headerSettled || (artwork?.posterURL == nil && artwork?.backdropURL == nil)
                || artwork.map(HeaderArtworkDecode.isInMemory) == true)
    }

    /// Artwork a title readied in the background left in memory, used until the page's own lookup.
    private var rememberedArtwork: DetailArtwork? {
        resolvedContext == nil ? store.rememberedDetailArtwork(for: media) : nil
    }

    private var logoInMemory: Bool {
        guard let url = DownloadFiles.artworkURL(logoURL) else { return false }
        return ArtworkPipeline.shared.cachedImage(for: url) != nil
    }

    private var artworkContext: String {
        titleKey + store.metadataConfigurationRevision
            + store.metadataRevision(for: [store.detailsCacheID(media)])
            + String(store.downloads.networkAvailable)
    }

    var body: some View {
        GeometryReader { viewport in
            let landscape = viewport.size.width > viewport.size.height
            // Keep the last resolved artwork while a refresh for the same title is pending, so a
            // background metadata update does not blank the header and collapse it for a moment.
            let remembered = rememberedArtwork
            let artwork =
                store.downloads.networkAvailable
                ? (resolvedContext != nil ? resolvedArtwork : remembered ?? DetailArtwork())
                : store.downloads.offlineDetailArtwork(for: media)
            let pending =
                resolvedContext != artworkContext && remembered == nil && store.hasMetadata(for: media)
                && store.downloads.networkAvailable
            let _ = firstDraw.decide(ready)
            let tall = artwork.posterURL != nil || artwork.backdropURL != nil || pending
            // A poster with the title printed on it replaces the page's own title.
            let titleInPoster = !landscape && artwork.posterShowsTitle
            // Landscape gives the artwork the whole screen, as a player's title page does.
            let height =
                landscape
                // The first row peeks into view on a large screen. With a header exactly one screen
                // tall, an iPad's scroll from the top kept jumping back as that row came into view.
                ? (viewport.size.height > 600 ? viewport.size.height - 120 : viewport.size.height)
                : (tall
                    // A tall iPad window shows more of the poster than a phone does.
                    ? min(max(620, viewport.size.height * 0.62), max(400, viewport.size.width * 1.25))
                    : min(420, max(280, viewport.size.width * 0.72)))
            ImmersiveScrollView(
                artwork: ImmersiveArtworkSource(
                    backdrop: artwork.backdropURL, poster: artwork.posterURL),
                headerHeight: (artwork.posterURL == nil && artwork.backdropURL == nil)
                    // End the hero 24pt below the description; the first section starts 16pt lower,
                    // on the page background, so the edge never cuts through a heading or row.
                    ? 0 : (landscape ? height : height + 16 + summaryHeight + 24),
                // The artwork scrolls with the content and ends on a clean edge, with no top blur.
                isLandscape: landscape, usesPortraitPoster: !landscape,
                bottomBleed: landscape ? 0 : 220, fadesUnderTopBar: true, fadesUnderTabBar: true
            ) {
                // Lazy, so sections below the fold (related titles, cast, crew) are built on demand.
                // One gap between every section, a little more after the header.
                // The header is the stack's first row, so the stack always has a row on screen. Kept
                // outside it, a deep pull at the top pushed every row of the stack below the screen;
                // with nothing left to anchor to, the stack threw the page's position hundreds of
                // points down in one frame, and the page shook as it sprang back.
                LazyVStack(alignment: .leading, spacing: 32) {
                    ZStack(alignment: landscape ? .bottomLeading : .bottom) {
                        Color.clear
                        if landscape {
                            // Title and description on the left, the actions on the right.
                            HStack(alignment: .bottom, spacing: 32) {
                                VStack(alignment: .leading, spacing: 12) {
                                    titleBlock(landscape: true)
                                    summary.frame(maxWidth: 440, alignment: .leading)
                                }
                                Spacer(minLength: 0)
                                actions.frame(maxWidth: 280)
                            }
                            .padding(.horizontal, 40).padding(.bottom, 28)
                        } else {
                            titleBlock(landscape: false).frame(maxWidth: .infinity)
                                .padding(.horizontal, 24).padding(.bottom, 20)
                                // Kept for VoiceOver and layout, but not drawn over the poster's own.
                                .opacity(titleInPoster ? 0 : 1)
                        }
                    }.frame(height: height)
                        // Edge to edge, and closer to the row under it than the sections are apart.
                        .padding(.horizontal, -24).padding(.bottom, (landscape ? 24 : 16) - 32)
                    VStack(alignment: .leading, spacing: landscape ? 24 : 16) {
                        if !landscape {
                            actions.frame(maxWidth: .infinity)
                            summary.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let links { links }
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: loadingSummary)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        summaryHeight = $0
                    }
                    .padding(.bottom, landscape ? 0 : 8)
                    content
                }.padding(.horizontal, 24).padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            // The header can still change once (artwork found or confirmed missing); ease that change.
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: tall)
            .opacity(revealed || firstDraw.instant ? 1 : 0)
            .onPreferenceChange(HeaderArtworkSettledKey.self) { headerSettled = $0 }
        }.ignoresSafeArea(.container, edges: .top)
            .background(Design.background).appScrollEdges()
            .navigationBarTitleDisplayMode(.inline)
            .fontDesign(.default).toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .task(id: artworkContext) {
                let request = artworkContext, title = titleKey
                // The header waits for the final artwork rather than showing the backdrop first,
                // which then gave way to the poster.
                var artwork = (try? await store.detailArtwork(for: media)) ?? DetailArtwork()
                guard !Task.isCancelled, request == artworkContext else { return }
                // A later refresh of the same title keeps the poster already shown, so it never
                // switches to another one while the page is open.
                if resolvedTitle == title, resolvedArtwork.posterURL != nil, artwork.posterURL != nil {
                    artwork = DetailArtwork(
                        textlessPosterURL: resolvedArtwork.textlessPosterURL,
                        backdropURL: artwork.backdropURL,
                        titledPosterURL: resolvedArtwork.titledPosterURL)
                }
                resolvedArtwork = artwork
                resolvedContext = request
                resolvedTitle = title
            }
            .task(id: logoURL) {
                if let url = DownloadFiles.artworkURL(logoURL) {
                    _ = try? await ArtworkPipeline.shared.image(for: url)
                    guard !Task.isCancelled else { return }
                }
                preparedLogo = logoURL ?? ""
            }
            .onAppear(perform: adoptRemembered)
            .onChange(of: ready, initial: true) { if ready { reveal() } }
            .task {
                // A slow connection shows what has arrived rather than a black page.
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { return }
                reveal()
            }
            .sheet(isPresented: $showingAbout) {
                AboutDescriptionView(title: media.name, description: media.description ?? "")
                    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
    }
}

extension ContentDetailLayout {
    /// A title readied in the background has its artwork and logo in memory already. Taking them
    /// as the page appears lets it open complete, instead of a few frames later.
    private func adoptRemembered() {
        if resolvedContext == nil, let artwork = store.rememberedDetailArtwork(for: media) {
            resolvedArtwork = artwork
            resolvedContext = artworkContext
            resolvedTitle = titleKey
        }
        if preparedLogo == nil, let logoURL, let url = DownloadFiles.artworkURL(logoURL),
            ArtworkPipeline.shared.cachedImage(for: url) != nil
        {
            preparedLogo = logoURL
        }
    }

    private func reveal() {
        guard !revealed else { return }
        // A page that was readied in the background is there as it opens, so it shows without a fade.
        withAnimation(reduceMotion || firstDraw.instant ? nil : .easeOut(duration: 0.3)) { revealed = true }
    }

    private func titleBlock(landscape: Bool) -> some View {
        VStack(alignment: landscape ? .leading : .center, spacing: 8) {
            if let badge {
                Text(badge).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            PosterTitle(
                name: media.name, logoURL: logoURL, compact: landscape,
                alignment: landscape ? .leading : .center)
        }
    }

    /// Two lines of the description; tapping opens the full text.
    @ViewBuilder private var summary: some View {
        if loadingSummary, media.description?.isEmpty ?? true {
            Text("Loading the description for this title.\nPlease wait a moment.")
                .font(.body).lineSpacing(4).lineLimit(2, reservesSpace: true)
                .redacted(reason: .placeholder).accessibilityHidden(true)
        } else if let description = media.description, !description.isEmpty {
            Button {
                showingAbout = true
            } label: {
                Text(description).font(.body).foregroundStyle(.secondary).lineSpacing(4)
                    .lineLimit(2).truncationMode(.tail).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("About. \(description)")
                .accessibilityHint("Opens the full description")
        }
    }
}

struct EpisodeSeasonPicker: View {
    let seasons: [Int]
    @Binding var season: Int?
    var body: some View {
        Menu {
            Picker("Season", selection: $season) {
                ForEach(seasons, id: \.self) { Text($0 == 0 ? "Specials" : "Season \($0)").tag(Optional($0)) }
            }
        } label: {
            HStack(spacing: 7) {
                Text(season.map { $0 == 0 ? "Specials" : "Season \($0)" } ?? "Season")
                    .font(.title2.bold()).foregroundStyle(.primary)
                Image(systemName: "chevron.up.chevron.down").font(.title3.weight(.bold)).foregroundStyle(
                    .gray)
            }.padding(.vertical, 3).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Choose a season")
            .sensoryFeedback(.selection, trigger: season)
    }
}

/// Remembers, from a page's first drawing, whether it could show at once. A reference, so setting it
/// while drawing doesn't redraw the page.
@MainActor private final class FirstDraw {
    private(set) var instant = false
    private var decided = false

    func decide(_ ready: Bool) {
        guard !decided else { return }
        decided = true
        instant = ready
    }
}
