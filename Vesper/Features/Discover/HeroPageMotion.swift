import SwiftUI
import VesperCore

/// Puts the page on screen in front, and gives touches and VoiceOver to it alone.
struct HeroPageTurn: ViewModifier {
    let position: ImmersiveArtworkPage
    let index: Int

    func body(content: Content) -> some View {
        let isCurrent = index == position.nearest
        content.zIndex(isCurrent ? 1 : 0).allowsHitTesting(isCurrent).accessibilityHidden(!isCurrent)
    }
}

/// The easing shared by the hero's titles and artwork as one page dissolves into the next.
enum HeroDissolve {
    /// Smoothstep: gentle at both ends, so a dissolve starts and settles softly.
    static func eased(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

/// Fades part of a hero page by how far the carousel is from it.
struct HeroPageFade: ViewModifier {
    enum Style {
        /// Eases out over the first half of a swipe, and the next page's eases in over the second.
        case dissolve
        /// Fully shown on the nearer page only, so solid buttons trade places unseen at the midpoint.
        case swap
    }

    let position: ImmersiveArtworkPage
    let index: Int
    let style: Style

    func body(content: Content) -> some View {
        // Reading the position here keeps per-frame updates inside this modifier, and only the two
        // pages a swipe is between read it at all.
        let opacity: CGFloat =
            switch style {
            case .dissolve where (0...1).contains(index - position.leading):
                1 - HeroDissolve.eased(abs(position.value - CGFloat(index)) * 2)
            case .dissolve: 0
            case .swap: index == position.nearest ? 1 : 0
            }
        content.opacity(opacity)
            .animation(position.isJumping ? .easeInOut(duration: 0.45) : nil, value: opacity)
    }
}

/// The hero's page dots. They follow the swipe, lighting the page nearer the finger.
struct HeroPageDots: View {
    let items: [MediaItem]
    let position: ImmersiveArtworkPage
    let select: (MediaItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = position.nearest % items.count
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                Button {
                    select(item)
                } label: {
                    Circle()
                        .fill(.white.opacity(index == current ? 1 : 0.35))
                        .frame(width: 5, height: 5).padding(.horizontal, 3).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page \(index + 1) of \(items.count), \(item.name)")
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: current)
    }
}
