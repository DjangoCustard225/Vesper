import SwiftUI
import VesperCore

/// How every title page is laid out: artwork with the title over it, the actions and description, then
/// `content`, the page's rows. Used online and for titles saved offline.
struct ContentDetailLayout<Actions: View, Content: View>: View {
    @Environment(AppStore.self) private var store
    let media: MediaItem
    let logoURL: String?
    /// A short label above the title, such as "New Season".
    var badge: String? = nil
    /// While details load, reserve the description's two lines so the page does not shift when it arrives.
    var loadingSummary = false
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
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    /// An iPad's layout, as on Discover's hero: Play under the title, and an info button in place of
    /// the description.
    private var isWide: Bool { widthClass == .regular && heightClass == .regular }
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

    // MARK: - Measurements

    /// How the page is laid out in the window it has now.
    private struct Shape {
        let isLandscape: Bool
        let artwork: DetailArtwork
        /// Whether there is artwork, or soon will be, so the header is tall enough for it.
        let isTall: Bool
        /// A poster with the title printed on it replaces the page's own title.
        let titleIsInPoster: Bool
        let headerHeight: CGFloat

        init(window: CGSize, artwork: DetailArtwork, artworkIsPending: Bool) {
            let hasArtwork = artwork.posterURL != nil || artwork.backdropURL != nil
            self.artwork = artwork
            isLandscape = window.width > window.height
            isTall = hasArtwork || artworkIsPending
            titleIsInPoster = !isLandscape && artwork.posterShowsTitle
            if isLandscape {
                // The artwork has the whole screen, as a player's title page does, with the first row
                // peeking into view on a large one. With a header exactly one screen tall, an iPad's
                // scroll from the top kept jumping back as that row came into view.
                headerHeight = window.height > 600 ? window.height - 120 : window.height
            } else if isTall {
                // A tall iPad window shows more of the poster than a phone does. A title printed on the
                // poster is near its foot, so there the buttons start under the whole poster.
                headerHeight = min(
                    max(620, window.height * 0.62),
                    max(400, window.width * (titleIsInPoster ? 1.45 : 1.33)))
            } else {
                headerHeight = min(420, max(280, window.width * 0.72))
            }
        }
    }

    private func shape(_ window: CGSize) -> Shape {
        guard store.downloads.networkAvailable else {
            let saved = store.downloads.offlineDetailArtwork(for: media)
            return Shape(window: window, artwork: saved, artworkIsPending: false)
        }
        // The last artwork stays while the same title is refreshed, so a metadata update in the
        // background doesn't blank the header and collapse it for a moment.
        let remembered = rememberedArtwork
        let artwork = resolvedContext != nil ? resolvedArtwork : remembered ?? DetailArtwork()
        return Shape(
            window: window, artwork: artwork,
            artworkIsPending: resolvedContext != artworkContext && remembered == nil
                && store.hasMetadata(for: media))
    }

    // MARK: - The page

    var body: some View {
        GeometryReader { viewport in
            let shape = shape(viewport.size)
            let _ = firstDraw.decide(ready)
            page(shape)
                .scrollIndicators(.hidden)
                // The header can still change once (artwork found or confirmed missing); ease that change.
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: shape.isTall)
                .opacity(revealed || firstDraw.instant ? 1 : 0)
                .onPreferenceChange(HeaderArtworkSettledKey.self) { headerSettled = $0 }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Design.background).appScrollEdges()
        .navigationBarTitleDisplayMode(.inline)
        .fontDesign(.default).toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task(id: artworkContext) { await findArtwork() }
        .task(id: logoURL) { await prepareLogo() }
        .onAppear(perform: adoptRemembered)
        .measuresScrolling("Title page")
        .onChange(of: ready, initial: true) { if ready { reveal() } }
        .task {
            // A slow connection shows what has arrived rather than a black page.
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            reveal()
        }
        .sheet(isPresented: $showingAbout) {
            AboutDescriptionView(
                title: media.name, facts: isWide ? media.factsLine : nil,
                description: media.description ?? "")
        }
    }

    private func page(_ shape: Shape) -> some View {
        let landscape = shape.isLandscape
        let hasArtwork = shape.artwork.posterURL != nil || shape.artwork.backdropURL != nil
        // The artwork ends just below the description. The first section starts lower, on the page's own
        // background, so the edge never cuts through a heading or row.
        let artworkHeight =
            landscape ? shape.headerHeight : shape.headerHeight + 16 + summaryHeight + (isWide ? 24 : 20)
        return ImmersiveScrollView(
            artwork: ImmersiveArtworkSource(
                backdrop: shape.artwork.backdropURL, poster: shape.artwork.posterURL,
                posterShowsTitle: shape.artwork.posterShowsTitle),
            headerHeight: hasArtwork ? artworkHeight : 0,
            // The artwork scrolls with the content and ends on a clean edge, with no top blur.
            isLandscape: landscape, usesPortraitPoster: !landscape, hasPanel: !landscape && !isWide,
            bottomBleed: landscape || !isWide ? 0 : 220
        ) {
            // One gap between every section, a little more after the header.
            //
            // Not lazy: a page has a handful of rows, and a lazy stack threw each away as it left the
            // screen and built it again on the way back, which held up the scroll, most of all for a
            // season's episodes.
            VStack(alignment: .leading, spacing: 32) {
                header(shape)
                underHeader(shape)
                content
            }
            .padding(.horizontal, Design.pageMargin).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// What lies over the artwork: the title, and in landscape everything else about it.
    private func header(_ shape: Shape) -> some View {
        ZStack(alignment: shape.isLandscape ? .bottomLeading : .bottom) {
            Color.clear
            if shape.isLandscape, isWide {
                VStack(alignment: .leading, spacing: 24) {
                    titleBlock(landscape: true)
                    wideActions
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // In line with the rows below.
                .padding(.horizontal, Design.pageMargin).padding(.bottom, 40)
            } else if shape.isLandscape {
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
                    .padding(.horizontal, Design.pageMargin).padding(.bottom, isWide ? 20 : 14)
                    // Kept for VoiceOver and layout, but not drawn over the poster's own.
                    .opacity(shape.titleIsInPoster ? 0 : 1)
            }
        }
        .frame(height: shape.headerHeight)
        // Edge to edge, and closer to the row under it than the sections are apart.
        .padding(.horizontal, -Design.pageMargin).padding(.bottom, (shape.isLandscape ? 24 : 16) - 32)
    }

    /// In portrait, the buttons and description under the title.
    private func underHeader(_ shape: Shape) -> some View {
        let landscape = shape.isLandscape
        return VStack(alignment: .leading, spacing: landscape ? 24 : isWide ? 16 : 12) {
            if !landscape, isWide {
                wideActions.frame(maxWidth: .infinity)
            } else if !landscape {
                actions.frame(maxWidth: .infinity)
                summary.frame(maxWidth: .infinity, alignment: .leading).padding(.top, -2)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: loadingSummary)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            summaryHeight = $0
        }
        .padding(.bottom, landscape ? 0 : 8)
    }

    private func titleBlock(landscape: Bool) -> some View {
        VStack(alignment: landscape ? .leading : .center, spacing: 12) {
            if let badge { TitleBadge(text: badge) }
            PosterTitle(
                name: media.name, logoURL: logoURL, compact: landscape,
                small: !landscape && !isWide,
                alignment: landscape ? .leading : .center)
        }
    }

    private var wideActions: some View {
        let described = media.description?.isEmpty == false
        return HStack(spacing: HeaderButtons.spacing) {
            // Kept in place while the description loads, so Play doesn't shift when it arrives.
            if described || loadingSummary {
                HeaderInfoButton(name: media.name) { showingAbout = true }.disabled(!described)
            }
            actions
        }
    }

    /// Two lines of the description; tapping opens the full text.
    @ViewBuilder private var summary: some View {
        if loadingSummary, media.description?.isEmpty ?? true {
            Text("Loading the description for this title.\nPlease wait a moment.")
                .font(.subheadline).lineLimit(2, reservesSpace: true)
                .redacted(reason: .placeholder).accessibilityHidden(true)
        } else if let description = media.description, !description.isEmpty {
            TitleDescription(text: description) { showingAbout = true }
        }
    }

    // MARK: - Getting ready

    private func findArtwork() async {
        let request = artworkContext, title = titleKey
        // The header waits for the final artwork rather than showing the backdrop first, which then gave
        // way to the poster.
        var artwork = (try? await store.detailArtwork(for: media)) ?? DetailArtwork()
        guard !Task.isCancelled, request == artworkContext else { return }
        // A later refresh of the same title keeps the poster already shown, so it never switches to
        // another one while the page is open.
        if resolvedTitle == title, resolvedArtwork.posterURL != nil, artwork.posterURL != nil {
            artwork = DetailArtwork(
                textlessPosterURL: resolvedArtwork.textlessPosterURL, backdropURL: artwork.backdropURL,
                titledPosterURL: resolvedArtwork.titledPosterURL)
        }
        resolvedArtwork = artwork
        resolvedContext = request
        resolvedTitle = title
    }

    private func prepareLogo() async {
        if let url = DownloadFiles.artworkURL(logoURL) {
            _ = try? await ArtworkPipeline.shared.image(for: url)
            guard !Task.isCancelled else { return }
        }
        preparedLogo = logoURL ?? ""
    }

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
}

/// A short label over a title's artwork, such as "New Season".
private struct TitleBadge: View {
    let text: String
    @ScaledMetric(relativeTo: .subheadline) private var textSize: CGFloat = 14.5
    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        Text(text).font(.system(size: textSize, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.black.opacity(0.5), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 1) }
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
