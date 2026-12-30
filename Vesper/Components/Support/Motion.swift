import SwiftUI

// Shared motion: how rows come to rest, and loading skeletons. Each effect steps aside when
// Reduce Motion is on.

extension View {
    /// A row that scrolls freely with a flick's momentum, then comes to rest on a whole card, as
    /// Apple TV's rows do. The margin is the gap before the first card, and the cards line up on
    /// it; the stride is one card's width plus the gap between cards.
    ///
    /// A card may draw past the row's edges: a press and hold grows the card before it lifts, and a
    /// row cut to its cards' height cropped it flat at the top and bottom until it rose above.
    func snapsToCards(margin: CGFloat, stride: CGFloat) -> some View {
        contentMargins(.horizontal, margin, for: .scrollContent)
            .scrollTargetBehavior(CardSnapping(stride: stride))
            .scrollClipDisabled()
    }

    /// Opens a row on one of its cards, by the card's `id`. Goes on the row's scroll view, whose cards
    /// need a `scrollTargetLayout`.
    func opensOnCard(_ id: String?, glides: Bool = false) -> some View {
        modifier(OpensOnCard(card: id, glides: glides))
    }

    /// A shadow drawn once into a picture with what casts it. A live one is blurred again on every
    /// frame its card moves.
    func bakedShadow(color: Color, radius: CGFloat, y: CGFloat) -> some View {
        let room = radius * 2 + abs(y)
        return shadow(color: color, radius: radius, y: y).padding(room).drawingGroup().padding(-room)
    }

    /// A slow breathing pulse for loading placeholders.
    func skeletonPulse() -> some View { modifier(SkeletonPulse()) }
}

/// Lands a flicked row on the card nearest to where its momentum would stop. The system's view
/// alignment only lands on cards already built, and a lazy row builds them as they scroll in, so
/// a long flick used to stop part-way through a card; on a phone it also allowed only one card
/// per flick.
private struct CardSnapping: ScrollTargetBehavior {
    let stride: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard stride > 1 else { return }
        // Offsets count the leading margin as content, so card n sits on the margin at n strides.
        let x = target.rect.minX
        let end = context.contentSize.width - context.containerSize.width
        // The end of the row stays where it is, so its last card shows whole.
        guard x < end - 1 else { return }
        target.rect.origin.x = min(max((x / stride).rounded() * stride, 0), end)
    }
}

/// Keeps a row's place apart from the row: it changes with every card that passes, and kept in the row's
/// own state it built all the cards again each time.
private struct OpensOnCard: ViewModifier {
    let card: String?
    /// A short glide shows why a row starts part-way through.
    let glides: Bool
    @State private var position = ScrollPosition(idType: String.self, edge: .leading)
    /// The card already opened on, so coming back to the page leaves the row where it was.
    @State private var opened: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.scrollPosition($position, anchor: .leading)
            .task(id: card) {
                guard let card, opened != card else { return }
                opened = card
                // Moves this row only, keeping the page around it still.
                withAnimation(glides && !reduceMotion ? .smooth(duration: 0.45) : nil) {
                    position.scrollTo(id: card, anchor: .leading)
                }
            }
    }
}

/// The add-to-library symbol, in the system's own motion: saving draws the checkmark on, as
/// iOS does, and removing it brings the plus back.
struct LibraryToggleSymbol: View {
    let saved: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if saved {
                Image(systemName: "checkmark").transition(.symbolEffect(.drawOn))
            } else {
                Image(systemName: "plus").transition(.symbolEffect(.appear))
            }
        }
        .animation(reduceMotion ? nil : .default, value: saved)
    }
}

private struct SkeletonPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.phaseAnimator([false, true]) { view, dimmed in
                view.opacity(dimmed ? 0.45 : 1)
            } animation: { _ in
                .easeInOut(duration: 0.9)
            }
        }
    }
}

struct SkeletonPoster: View {
    var width: CGFloat? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: Design.posterCornerRadius, style: .continuous)
            .fill(Design.skeleton)
            .aspectRatio(2 / 3, contentMode: .fit)
            .frame(width: width)
    }
}

/// A poster row's shape while its titles load, so the page keeps its layout.
struct SkeletonShelf: View {
    var showsTitle = true
    var horizontalPadding: CGFloat = 20
    @Environment(\.posterWidth) private var posterWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle {
                Capsule().fill(Design.skeleton).frame(width: 150, height: 20)
                    .padding(.horizontal, horizontalPadding).padding(.vertical, 6)
            }
            HStack(spacing: Design.posterSpacing) {
                ForEach(0..<12, id: \.self) { _ in SkeletonPoster(width: posterWidth) }
            }
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .frame(height: posterWidth * 1.5, alignment: .topLeading)
            .clipped()
        }
        .skeletonPulse()
        .accessibilityElement().accessibilityLabel("Loading")
    }
}

/// A poster grid's shape while its titles load.
struct SkeletonGrid: View {
    /// How many on a phone. A wide window holds more to a row, so it shows enough to fill the screen.
    var count = 12
    @Environment(\.posterWidth) private var posterWidth

    var body: some View {
        LazyVGrid(columns: Design.columns(posterWidth: posterWidth), alignment: .leading, spacing: 16) {
            ForEach(0..<(posterWidth > Design.posterWidth ? 42 : count), id: \.self) { _ in
                SkeletonPoster()
            }
        }
        .skeletonPulse()
        .accessibilityElement().accessibilityLabel("Loading")
    }
}
