import SwiftUI
import VesperCore

/// Who is in what is playing.
struct PlayerCastSection: View {
    let people: [PersonReference]
    let height: CGFloat
    let margin: CGFloat
    let open: (PersonReference) -> Void

    /// What's left for the portrait above a name and a role.
    private var width: CGFloat { max(60, height - 48).rounded() }

    var body: some View {
        PlayerCardRow(margin: margin, cardWidth: width, spacing: 16) {
            ForEach(people) { person in
                Button {
                    open(person)
                } label: {
                    PersonPortraitLabel(person: person, width: width)
                }
                .buttonStyle(.card).accessibilityElement(children: .combine)
                .accessibilityHint("Closes the video and opens their movies and shows")
            }
        }
    }
}

/// Titles like the one playing.
struct PlayerRelatedSection: View {
    let titles: [MediaItem]
    let height: CGFloat
    let margin: CGFloat
    let open: (MediaItem) -> Void
    @Environment(\.displayScale) private var displayScale

    private var width: CGFloat { ((height - 6) / 1.5).rounded(.down) }

    var body: some View {
        PlayerCardRow(margin: margin, cardWidth: width, spacing: Design.posterSpacing) {
            ForEach(titles, id: \.key) { item in
                Button {
                    open(item)
                } label: {
                    PosterPicture(
                        url: item.poster, size: PosterFinish.size(width: width, scale: displayScale)
                    )
                    .frame(width: width, height: width * 1.5).contentShape(Rectangle())
                }
                .buttonStyle(.card).accessibilityLabel(item.name)
                .accessibilityHint("Closes the video and opens its page")
            }
        }
    }
}

/// A row that scrolls past the player's side margin to the window's edge.
struct PlayerCardRow<Cards: View>: View {
    let margin: CGFloat
    let cardWidth: CGFloat
    let spacing: CGFloat
    @ViewBuilder let cards: Cards

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) { cards }.scrollTargetLayout()
        }
        .snapsToCards(margin: margin, stride: cardWidth + spacing)
        .scrollIndicators(.hidden).padding(.horizontal, -margin)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
