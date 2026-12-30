import SwiftUI

struct ImmersiveScrollView<Content: View>: View {
    let artwork: ImmersiveArtworkSource
    let headerHeight: CGFloat
    var artworks: [ImmersiveArtworkSource] = []
    /// The hero carousel's page position. Only the backdrop reads it, so paging does not
    /// re-evaluate the page that owns this view on every frame.
    var artworkPage: ImmersiveArtworkPage? = nil
    var isLandscape = false
    var usesPortraitPoster = false
    /// Settle the artwork into a flat shade of its colour that ends in a clean edge: a phone's title page.
    var hasPanel = false
    /// How far the artwork's blurred fade continues past the header, behind the first content rows.
    var bottomBleed: CGFloat = 0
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
            // Content fades softly under the tab bar. A landscape header that fills the screen stays clear
            // of it until the page scrolls.
            .scrollEdgeEffectHidden(isLandscape && !scrolled, for: .bottom)
            // At rest the artwork reaches the top unobstructed; fade only once content moves under the bar,
            // or the clock.
            .scrollEdgeEffectHidden(!scrolled, for: .top)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // Clamped so per-frame updates stop once the header has scrolled away.
                min(headerHeight + bottomBleed, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, value in
                offset.move(to: value, past: headerHeight + bottomBleed)
                let isScrolled = value > 4
                if isScrolled != scrolled { scrolled = isScrolled }
            }
            .background(alignment: .top) {
                ImmersiveScrollBackdrop(
                    artwork: artwork, headerHeight: headerHeight, artworks: artworks,
                    artworkPage: artworkPage, isLandscape: isLandscape,
                    usesPortraitPoster: usesPortraitPoster, hasPanel: hasPanel,
                    bottomBleed: headerHeight > 0 ? bottomBleed : 0,
                    zoomsOnPull: !reduceMotion, offset: offset
                )
                // Artwork runs under the landscape side insets, edge to edge; content stays inside them.
                .ignoresSafeArea(.container, edges: .horizontal)
            }
    }
}

@MainActor @Observable
final class ImmersiveScrollOffset {
    /// The artwork's pace against the content's as the page scrolls up.
    static let drift: CGFloat = 0.55
    private(set) var value: CGFloat = 0
    /// The header has scrolled out of sight.
    private(set) var isPast = false

    func move(to offset: CGFloat, past end: CGFloat) {
        value = offset
        let isPast = offset >= end
        if isPast != self.isPast { self.isPast = isPast }
    }
}

/// A carousel's fractional page, shared by reference between the carousel and the backdrop.
@MainActor @Observable
final class ImmersiveArtworkPage {
    var value: CGFloat = 0 {
        didSet {
            let nearest = Int(max(0, value).rounded()), leading = Int(max(0, value))
            if nearest != self.nearest { self.nearest = nearest }
            if leading != self.leading { self.leading = leading }
        }
    }
    /// The page nearest the finger, for what only changes from one page to the next.
    private(set) var nearest = 0
    /// The page a swipe is leaving; the one after it is arriving.
    private(set) var leading = 0
    /// True while the carousel jumps straight to a distant page. Artwork and titles then
    /// dissolve on their own clock instead of following the scroll position.
    var isJumping = false
}

/// Only this moves with the page. Each frame of a scroll shifts and clips a picture already drawn;
/// catalogs and playback rows keep their layout, and the artwork inside isn't built again.
private struct ImmersiveScrollBackdrop: View {
    let artwork: ImmersiveArtworkSource
    let headerHeight: CGFloat
    let artworks: [ImmersiveArtworkSource]
    let artworkPage: ImmersiveArtworkPage?
    let isLandscape: Bool
    let usesPortraitPoster: Bool
    let hasPanel: Bool
    let bottomBleed: CGFloat
    let zoomsOnPull: Bool
    let offset: ImmersiveScrollOffset

    var body: some View {
        ImmersiveHeaderArtwork(
            artwork: artwork, headerHeight: headerHeight, artworks: artworks, artworkPage: artworkPage,
            isLandscape: isLandscape, usesPortraitPoster: usesPortraitPoster, hasPanel: hasPanel,
            bottomBleed: bottomBleed, zoomsOnPull: zoomsOnPull, offset: offset
        )
        .modifier(
            ImmersiveScrollMotion(
                offset: offset, height: headerHeight + bottomBleed, parallax: zoomsOnPull,
                fadesEdge: !hasPanel)
        )
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ImmersiveScrollMotion: ViewModifier {
    let offset: ImmersiveScrollOffset
    let height: CGFloat
    let parallax: Bool
    /// Off for a header that ends in a flat panel, which keeps its clean edge.
    let fadesEdge: Bool

    func body(content: Content) -> some View {
        let scrollOffset = offset.value
        // The artwork drifts up at a slower pace than the content (parallax) and zooms only on a
        // pull at the top. Reduce Motion keeps it moving with the content.
        let artworkOffset = max(0, scrollOffset) * (parallax ? ImmersiveScrollOffset.drift : 1)
        let visibleHeight = max(0, height - scrollOffset)
        // A pull enlarges the finished header, shading and all, from its top edge.
        let zoom = parallax ? 1 + max(0, -scrollOffset) / max(height, 1) : 1
        content
            .scaleEffect(zoom, anchor: .top)
            .offset(y: -artworkOffset)
            // Clip to the part of the header (and its fade) still on screen. A clipping frame is a
            // plain layer bound; a mask that changes every frame forces an offscreen render.
            .frame(height: visibleHeight, alignment: .top).clipped()
            // The slower artwork reaches past the header's edge, so fade it out where the content begins.
            // It eases in over the first stretch of scrolling: shown at once, it flashed in over a
            // landscape header, whose artwork reaches the bottom of the screen.
            .overlay(alignment: .bottom) {
                if fadesEdge, parallax, scrollOffset > 0, visibleHeight > 0 {
                    LinearGradient(colors: [.clear, Design.background], startPoint: .top, endPoint: .bottom)
                        .frame(height: min(160, visibleHeight))
                        .opacity(min(1, scrollOffset / 80))
                }
            }
    }
}

/// The header's artwork, at a size of its own that neither scrolling nor pulling changes.
private struct ImmersiveHeaderArtwork: View {
    let artwork: ImmersiveArtworkSource
    let headerHeight: CGFloat
    let artworks: [ImmersiveArtworkSource]
    let artworkPage: ImmersiveArtworkPage?
    let isLandscape: Bool
    let usesPortraitPoster: Bool
    let hasPanel: Bool
    let bottomBleed: CGFloat
    let zoomsOnPull: Bool
    let offset: ImmersiveScrollOffset

    var body: some View {
        GeometryReader { viewport in
            if headerHeight > 0 {
                if artworks.isEmpty {
                    // Artwork remains outside the moving content, pinned during deep pulls.
                    ImmersiveArtwork(
                        source: artwork, isLandscape: isLandscape, usesPortraitPoster: usesPortraitPoster,
                        panel: hasPanel ? offset : nil, driftsOnScroll: zoomsOnPull
                    )
                    .frame(width: viewport.size.width, height: headerHeight + bottomBleed)
                } else if let artworkPage {
                    pages(artworkPage, width: viewport.size.width)
                }
            }
        }
        .frame(height: headerHeight + bottomBleed)
    }

    /// Pages dissolve into each other in place, following the carousel's position. Neighbours stay
    /// loaded, invisible, so a swipe either way starts at once.
    private func pages(_ position: ImmersiveArtworkPage, width: CGFloat) -> some View {
        let page = min(position.leading, artworks.count - 1)
        return ZStack {
            ForEach(artworks.indices, id: \.self) { index in
                if abs(index - page) <= 1 {
                    ImmersiveArtwork(
                        source: artworks[index], isLandscape: isLandscape,
                        // Nothing to see once the page has scrolled on.
                        drifts: zoomsOnPull && index == page && !offset.isPast && !PowerSaving.shared.isOn,
                        bleed: bottomBleed
                    )
                    .frame(width: width, height: headerHeight + bottomBleed)
                    .modifier(HeroPageDissolve(position: position, index: index, grows: zoomsOnPull))
                    .transition(.opacity)
                }
            }
        }
        // A jump between distant pages dissolves directly from one artwork to the other.
        .animation(position.isJumping ? .easeInOut(duration: 0.55) : nil, value: page)
        .frame(width: width, height: headerHeight + bottomBleed, alignment: .top)
        .clipped()
    }
}

/// One hero picture's part in a swipe. Only this follows the finger; the pictures aren't built again.
private struct HeroPageDissolve: ViewModifier {
    let position: ImmersiveArtworkPage
    let index: Int
    let grows: Bool

    func body(content: Content) -> some View {
        let leading = position.leading
        // Only the arriving page changes: the one it covers stays solid, and the rest are hidden.
        let shown: CGFloat =
            index == leading + 1
            ? HeroDissolve.eased(position.value - CGFloat(leading)) : index == leading ? 1 : 0
        content
            // The incoming page settles in from a touch larger as it appears, so the dissolve reads as
            // one picture arriving, not two overlaid.
            .scaleEffect(index == leading + 1 && grows ? 1 + 0.045 * (1 - shown) : 1)
            // Fade the page as one picture. Faded layer by layer, the sharp artwork shows through its
            // own blur and ends in a hard line.
            .compositingGroup()
            .opacity(shown)
    }
}
