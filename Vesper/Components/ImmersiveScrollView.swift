import SwiftUI
import VesperCore

struct ImmersiveScrollView<Content: View>: View {
    let artwork: ImmersiveArtworkSource
    let headerHeight: CGFloat
    var artworks: [ImmersiveArtworkSource] = []
    /// The hero carousel's page position. Only the backdrop reads it, so paging does not
    /// re-evaluate the page that owns this view on every frame.
    var artworkPage: ImmersiveArtworkPage? = nil
    var isLandscape = false
    var usesPortraitPoster = false
    /// How far the artwork's blurred fade continues past the header, behind the first content rows.
    var bottomBleed: CGFloat = 0
    /// Softly fade content under the top bar so it never overlaps the bar's buttons.
    var fadesUnderTopBar = false
    /// Softly fade content under the tab bar. A landscape header that fills the screen stays
    /// clear of it until the page scrolls.
    var fadesUnderTabBar = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder var content: Content
    @State private var offset = ImmersiveScrollOffset()
    /// Flips only when crossing the threshold, so the page body is not re-evaluated every frame.
    @State private var scrolled = false

    var body: some View {
        ScrollView { content }
            // Keep the scroll view in charge of its changing safe area as the native tab bar
            // contracts. Content can continue behind the bar without a clipped black strip.
            .scrollClipDisabled()
            .scrollEdgeEffectHidden(!(fadesUnderTabBar && (scrolled || !isLandscape)), for: .bottom)
            // At rest the artwork reaches the top unobstructed; fade only once content moves under the bar.
            .scrollEdgeEffectHidden(!(fadesUnderTopBar && scrolled), for: .top)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // Clamped so per-frame updates stop once the header has scrolled away.
                min(headerHeight + bottomBleed, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, value in
                offset.value = value
                let isScrolled = value > 4
                if isScrolled != scrolled { scrolled = isScrolled }
            }
            .background(alignment: .top) {
                ImmersiveScrollBackdrop(
                    artwork: artwork, headerHeight: headerHeight, artworks: artworks,
                    artworkPage: artworkPage, isLandscape: isLandscape,
                    usesPortraitPoster: usesPortraitPoster, bottomBleed: headerHeight > 0 ? bottomBleed : 0,
                    zoomsOnPull: !reduceMotion, offset: offset
                )
                // Artwork runs under the landscape side insets, edge to edge; content stays inside them.
                .ignoresSafeArea(.container, edges: .horizontal)
            }
    }
}

@MainActor @Observable
private final class ImmersiveScrollOffset {
    var value: CGFloat = 0
}

/// A carousel's fractional page, shared by reference between the carousel and the backdrop.
@MainActor @Observable
final class ImmersiveArtworkPage {
    var value: CGFloat = 0
    /// True while the carousel jumps straight to a distant page. Artwork and titles then
    /// dissolve on their own clock instead of following the scroll position.
    var isJumping = false
}

/// Only the backdrop observes per-frame scrolling. Catalogs and playback rows retain their layout.
private struct ImmersiveScrollBackdrop: View {
    let artwork: ImmersiveArtworkSource
    let headerHeight: CGFloat
    let artworks: [ImmersiveArtworkSource]
    let artworkPage: ImmersiveArtworkPage?
    let isLandscape: Bool
    let usesPortraitPoster: Bool
    let bottomBleed: CGFloat
    let zoomsOnPull: Bool
    let offset: ImmersiveScrollOffset

    var body: some View {
        let scrollOffset = offset.value
        // The artwork drifts up at a slower pace than the content (parallax) and zooms only on a
        // pull at the top. Reduce Motion keeps it moving with the content.
        let artworkOffset = max(0, scrollOffset) * (zoomsOnPull ? 0.55 : 1)
        let pullDistance = zoomsOnPull ? max(0, -scrollOffset) : 0
        let visibleHeight = max(0, headerHeight + bottomBleed - scrollOffset)
        return GeometryReader { viewport in
            if headerHeight > 0 {
                // Artwork remains outside the moving content, pinned during deep pulls.
                if artworks.isEmpty {
                    ImmersiveArtwork(
                        source: artwork, isLandscape: isLandscape, pullDistance: pullDistance,
                        usesPortraitPoster: usesPortraitPoster
                    )
                    .frame(width: viewport.size.width, height: headerHeight + bottomBleed)
                    .offset(y: -artworkOffset)
                } else {
                    // Pages dissolve into each other in place, following the carousel's position.
                    // Neighbours stay loaded, invisible, so a swipe either way starts at once.
                    let position = min(max(artworkPage?.value ?? 0, 0), CGFloat(artworks.count - 1))
                    let page = Int(position)
                    let fraction = HeroDissolve.eased(position - CGFloat(page))
                    ZStack {
                        ForEach(artworks.indices, id: \.self) { index in
                            if abs(index - page) <= 1 {
                                ImmersiveArtwork(
                                    source: artworks[index], isLandscape: isLandscape,
                                    pullDistance: pullDistance, drifts: zoomsOnPull && index == page,
                                    bleed: bottomBleed
                                )
                                .frame(width: viewport.size.width, height: headerHeight + bottomBleed)
                                // The incoming page settles in from a touch larger as it appears, so
                                // the dissolve reads as one picture arriving, not two overlaid.
                                .scaleEffect(
                                    index == page + 1 && zoomsOnPull ? 1 + 0.045 * (1 - fraction) : 1,
                                    anchor: .center
                                )
                                // Fade the page as one picture. Faded layer by layer, the sharp
                                // artwork shows through its own blur and ends in a hard line.
                                .compositingGroup()
                                .opacity(index == page ? 1 : index == page + 1 ? fraction : 0)
                                .transition(.opacity)
                            }
                        }
                    }
                    // A jump between distant pages dissolves directly from one artwork to the other.
                    .animation(artworkPage?.isJumping == true ? .easeInOut(duration: 0.55) : nil, value: page)
                    // Grows with a pull, as each page stretches to follow the content down. Kept to
                    // the header's height, a pull opened a black gap below it where nothing bleeds.
                    .frame(
                        width: viewport.size.width, height: headerHeight + bottomBleed + pullDistance,
                        alignment: .top
                    )
                    .clipped()
                    .offset(y: -artworkOffset)
                }
            }
        }
        // Clip to the part of the header (and its fade) still on screen. A clipping frame is a
        // plain layer bound; a mask that changes every frame forces an offscreen render.
        .frame(height: visibleHeight, alignment: .top).clipped()
        // The slower artwork reaches past the header's edge, so fade it out where the content begins.
        // It eases in over the first stretch of scrolling: shown at once, it flashed in over a
        // landscape header, whose artwork reaches the bottom of the screen.
        .overlay(alignment: .bottom) {
            if zoomsOnPull, scrollOffset > 0, visibleHeight > 0 {
                LinearGradient(colors: [.clear, Design.background], startPoint: .top, endPoint: .bottom)
                    .frame(height: min(160, visibleHeight))
                    .opacity(min(1, scrollOffset / 80))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
