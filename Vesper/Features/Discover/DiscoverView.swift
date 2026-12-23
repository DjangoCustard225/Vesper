import SwiftUI
import TipKit
import VesperCore

struct DiscoverView: View {
    @Environment(AppStore.self) private var store
    @State private var heroPage = ImmersiveArtworkPage()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let items = store.heroItems
        let continuing = store.showContinueWatching ? store.continueWatching : []
        // Until the first catalogs arrive, the hero's place is held so the page doesn't jump down
        // when it lands. A hero that turns out to have nothing to show gives the space back.
        let heroPending =
            items.isEmpty && !store.catalogPresentation.rows.isEmpty
            && (store.isLoading || (store.feeds.isEmpty && store.tmdbFeeds.isEmpty))
        return GeometryReader { viewport in
            // A wide window, such as a full-screen iPad, lays the hero out as the TV app does there:
            // a wide picture over part of the screen, title and buttons on the left, rows below.
            let wide = sizeClass == .regular
            let isLandscape = wide || viewport.size.width > viewport.size.height
            let insets = viewport.safeAreaInsets
            // A phone in landscape fills the whole screen, down past the tab bar, with the title and
            // buttons raised clear of it. Portrait leaves the next row peeking below.
            let heroHeight =
                wide
                // Landscape gives the picture most of the screen, with the first row peeking below.
                ? viewport.size.height * (viewport.size.width > viewport.size.height ? 0.76 : 0.62)
                : isLandscape
                    ? viewport.size.height + insets.bottom
                    : Design.heroHeight(forScreen: viewport.size.height + insets.bottom)
            let heroClearance = isLandscape && !wide ? max(insets.bottom, 64) : 0
            ImmersiveScrollView(
                artwork: ImmersiveArtworkSource(backdrop: nil, poster: nil),
                headerHeight: items.isEmpty ? 0 : heroHeight,
                // One backdrop per carousel page, including the repeat of the first at the end.
                artworks: HeroCarousel.pages(items).map {
                    ImmersiveArtworkSource(
                        backdrop: $0.item.background, poster: $0.item.poster,
                        prefersPoster: $0.item.type == "series")
                },
                artworkPage: heroPage, isLandscape: isLandscape,
                // The hero's colours carry on behind the first rows instead of ending on black.
                bottomBleed: isLandscape ? 0 : 280, fadesUnderTopBar: false, fadesUnderTabBar: true
            ) {
                VStack(alignment: .leading, spacing: 24) {
                    ZStack {
                        if !items.isEmpty {
                            HeroCarousel(
                                items: items, height: heroHeight, isLandscape: isLandscape, stacksTitle: wide,
                                centersTitle: viewport.size.width < viewport.size.height,
                                sideInsets: (insets.leading, insets.trailing), bottomClearance: heroClearance,
                                horizontalPage: heroPage
                            )
                            .id(store.heroCatalogID)
                            .transition(.opacity)
                        } else if heroPending {
                            HeroPlaceholder().frame(height: heroHeight).transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: items.isEmpty)
                    if !continuing.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Continue Watching").font(.title2.bold()).padding(.horizontal, 20)
                            TipView(TitleOptionsTip()).padding(.horizontal, 20)
                            ContinueWatchingShelf(records: continuing)
                        }
                    }
                    HomeUpNext()
                    HomeCatalogSections(width: viewport.size.width)
                }.padding(.bottom, 20).frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea(.container, edges: items.isEmpty && !heroPending ? [] : .top)
        .appBackground()
        // The bar stays, clear and empty, rather than hidden. Opening a title from a page
        // without a top bar, then letting go of a swipe back, left that title page without its back
        // and library buttons.
        .navigationTitle("Discover").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar).toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) } }
        .onChange(of: store.heroCatalogID) { _, _ in
            heroPage.value = 0
        }
        .modifier(HomeFailureRecovery())
    }
}

/// Asks again for Home rows that failed once the network comes back or the app returns to the
/// foreground, as the row's Try Again button does. Rows that loaded keep their titles.
private struct HomeFailureRecovery: ViewModifier {
    @Environment(AppStore.self) private var store

    func body(content: Content) -> some View {
        // Read only while a row has failed, so Home doesn't redraw for reconnects when all is well.
        let failed = store.catalogPresentation.rows.contains { $0.error != nil }
        content.onChange(of: failed ? NetworkRecovery.shared.revision : 0) { previous, revision in
            // A row failing, or recovering, switches between zero and the count; only the count
            // moving on while a row is still failed is a reason to ask again.
            guard previous != 0, revision != 0, !store.isLoading else { return }
            Task { await store.refresh(preservingUnchanged: true) }
        }
    }
}

/// Holds the hero's place while its catalog loads, in the same quiet pulse the artwork fades in over.
private struct HeroPlaceholder: View {
    var body: some View {
        Rectangle().fill(Design.skeleton).skeletonPulse()
            .overlay {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.35), .black], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea(.container, edges: .horizontal)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct HomeCatalogSections: View {
    @Environment(AppStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    let width: CGFloat
    @State private var prefetch = ArtworkPrefetchState()

    var body: some View {
        let presentation = store.catalogPresentation
        let catalogs = presentation.rows
        let rows = presentation.prefetchRows
        return LazyVStack(alignment: .leading, spacing: 24) {
            if store.isLoading && store.feeds.isEmpty && store.tmdbFeeds.isEmpty {
                ForEach(0..<3, id: \.self) { _ in SkeletonShelf() }
            }
            if store.tmdbCredential == nil {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Discover with TMDB").font(.title2.bold())
                    Text(
                        "Add your TMDB key in Settings to browse movies, series, and cast portraits."
                    ).foregroundStyle(.secondary)
                    NavigationLink {
                        TMDBSettingsView()
                    } label: {
                        Label("Connect TMDB", systemImage: "key").accentButtonForeground()
                    }.buttonStyle(.glassProminent)
                }.padding(24)
            }
            ForEach(catalogs) { row in
                HomeCatalogShelf(row: row)
                    .onScrollVisibilityChange(threshold: 0.01) { active in
                        prefetch.visibility(active, id: row.id, rows: rows)
                    }
            }
            if catalogs.isEmpty, store.tmdbCredential != nil {
                ContentUnavailableView {
                    Label("No visible catalogs", systemImage: "rectangle.stack")
                } actions: {
                    NavigationLink("Manage Catalogs") { CatalogSettingsView() }
                }
            }
        }
        .modifier(HomeCatalogPrefetch(prefetch: prefetch, rows: rows, width: width, scale: displayScale))
        .onDisappear { prefetch.reset() }
    }
}

/// Visibility changes invalidate this modifier, leaving the catalog hierarchy alone.
private struct HomeCatalogPrefetch: ViewModifier {
    let prefetch: ArtworkPrefetchState
    let rows: [ArtworkPrefetchWindow.Row]
    let width: CGFloat
    let scale: CGFloat
    @Environment(\.posterWidth) private var posterWidth

    func body(content: Content) -> some View {
        content.prefetchArtwork(
            prefetch.urls(rows: rows, width: width, posterWidth: posterWidth),
            size: ArtworkDecodeSize(width: posterWidth, height: posterWidth * 1.5, scale: scale),
            later: prefetch.later(rows: rows, width: width, posterWidth: posterWidth))
    }
}

private struct HomeCatalogShelf: View {
    @Environment(AppStore.self) private var store
    let row: HomeCatalogRow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                switch row.catalog {
                case .addon(let feed): CatalogView(feed: feed)
                case .tmdb(let catalog): TMDBCatalogView(catalog: catalog)
                case .combined(let group): CombinedCatalogView(group: group)
                }
            } label: {
                CatalogHeading(title: row.title)
            }.buttonStyle(.plain).accessibilityLabel("See all \(row.title)").padding(.horizontal, 20)
            if let error = row.error {
                // Rows that loaded keep their titles; only the ones that failed are asked again.
                ErrorNotice(message: error) { Task { await store.refresh(preservingUnchanged: true) } }
                    .padding(.horizontal, 20)
            }
            if row.items.isEmpty, row.error == nil {
                if row.isLoading {
                    SkeletonShelf(showsTitle: false)
                } else if case .combined(let group) = row.catalog,
                    row.isUnavailable
                {
                    NavigationLink("Edit Catalog") { CombinedCatalogEditor(group: group) }
                        .padding(.horizontal, 20)
                } else {
                    Text("No titles in this catalog yet.").font(.subheadline).foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                }
            } else if !row.items.isEmpty {
                PosterShelf(items: row.items)
            }
        }
    }
}

struct FeaturedCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: MediaItem
    var presentation: HeroPresentation?
    let height: CGFloat
    let isLandscape: Bool
    /// Title with Play and + under it, on the left, as on a wide window. Otherwise, in landscape,
    /// the title is on the left and the buttons on the right.
    var stacksTitle = false
    /// A stacked title and buttons sit in the middle, as on an iPad held upright.
    var centersTitle = false
    /// Landscape side insets the card spans, so its title and buttons stay clear of them.
    var sideInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    /// Space kept free at the bottom for the tab bar when the card runs behind it.
    var bottomClearance: CGFloat = 0
    /// The carousel's position and this card's page in it. The title dissolves with the artwork
    /// while Play and + stay solid, switching to the next title's at the midpoint.
    var page: (position: ImmersiveArtworkPage, index: Int)? = nil

    private var media: MediaItem { presentation?.media ?? item }

    private var saved: Bool { store.contains(media) }

    var body: some View {
        ZStack(alignment: isLandscape ? .bottomLeading : .bottom) {
            // The whole card opens the title. VoiceOver reaches the same page through the title below,
            // so it isn't read twice.
            NavigationLink {
                DetailView(item: media)
            } label: {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHidden(true)
            Group {
                if isLandscape && stacksTitle {
                    VStack(alignment: centersTitle ? .center : .leading, spacing: 20) {
                        title.frame(maxWidth: 420, alignment: centersTitle ? .center : .leading)
                        buttons
                    }
                    .frame(maxWidth: .infinity, alignment: centersTitle ? .center : .leading)
                } else if isLandscape {
                    // Landscape: the title on the left, Play and + on the right, both sitting on the
                    // same bottom line so the artwork between them stays clear.
                    HStack(alignment: .bottom, spacing: 24) {
                        title.frame(maxWidth: 380, alignment: .leading)
                        Spacer(minLength: 0)
                        buttons
                    }
                } else {
                    VStack(spacing: 20) {
                        title
                        buttons
                    }.frame(maxWidth: .infinity)
                }
            }
            .padding(.leading, (isLandscape ? 40 : 24) + sideInsets.leading)
            .padding(.trailing, (isLandscape ? 40 : 24) + sideInsets.trailing)
            .padding(.bottom, (isLandscape ? 32 : 48) + bottomClearance)
        }
        .frame(height: height)
    }

    @ViewBuilder private var title: some View {
        if let page {
            titleLink.modifier(HeroPageFade(position: page.position, index: page.index, style: .dissolve))
        } else {
            titleLink
        }
    }

    @ViewBuilder private var buttons: some View {
        if let page {
            actions.modifier(HeroPageFade(position: page.position, index: page.index, style: .swap))
        } else {
            actions
        }
    }

    private var titleLink: some View {
        NavigationLink {
            DetailView(item: media)
        } label: {
            PosterTitle(
                name: media.name, logoURL: nil, preparedImage: presentation?.titleImage,
                isLoading: presentation == nil, compact: isLandscape,
                alignment: isLandscape && !centersTitle ? .leading : .center
            )
            // The title logo fades in when it's ready rather than popping in.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: presentation == nil)
        }.buttonStyle(.plain).accessibilityLabel("Details for \(media.name)")
    }

    private var actions: some View {
        HStack(spacing: 12) {
            NavigationLink {
                DetailView(item: media, startPlayback: true)
            } label: {
                Label("Play", systemImage: "play.fill")
                    .font(.headline).padding(.horizontal, 30).frame(minHeight: 48)
            }.buttonStyle(PrimaryPlayButtonStyle())
                .accessibilityLabel("Play \(media.name)")
            Button {
                Haptics.play(saved ? .light : .success)
                store.toggleLibrary(media)
            } label: {
                LibraryToggleSymbol(saved: saved)
                    .font(.title3.weight(.semibold)).frame(width: 48, height: 48)
                    .foregroundStyle(.white)
            }.buttonStyle(.glass).buttonBorderShape(.circle)
                .accessibilityLabel(
                    saved ? "Remove \(media.name) from library" : "Add \(media.name) to library"
                )
                .accessibilityValue(saved ? "Saved" : "Not saved")
        }
    }
}
