import SwiftUI
import VesperCore

/// What a title's pop-up shows, as in Apple's TV app: the card's picture, larger, with a small
/// label, the title and a line of facts under it.
struct TitlePreviewContent {
    /// The picture, in the same shape as the card's: a poster for a poster, a still for an episode.
    var artwork: String?
    /// Shown while the picture loads, and in its place when there is none.
    var fallbackArtwork: String?
    /// The picture's width over its height: 2:3 for a poster, 16:9 for a still.
    var artworkAspect: CGFloat
    /// A small line above the title, such as "Episode 2".
    var kicker: String? = nil
    var title: String
    var details: [String?] = []

    var detailLine: String {
        details.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One entry in a title pop-up's menu.
struct TitlePreviewAction: Identifiable {
    let title: String
    let systemImage: String
    let perform: () -> Void
    var id: String { title }
}

extension View {
    /// Opens the system's context menu on a press and hold, with its preview drawn as Apple's TV app
    /// draws its own: the card's picture, larger, on a dark platter with the title under it. The
    /// system lifts the card, grows the preview out of it and puts it back, and brings its own menu,
    /// haptics, pointer and VoiceOver support.
    ///
    /// The preview keeps the card's shape and picture, so the system's cross-fade from the card to
    /// the preview reads as the card growing, rather than one picture turning into another.
    func titlePreview(
        cornerRadius: CGFloat, content: @escaping () -> TitlePreviewContent,
        actions: @escaping () -> [TitlePreviewAction]
    ) -> some View {
        // The lifted card keeps its own rounded corners instead of a square outline.
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return contentShape(.contextMenuPreview, shape)
            .contextMenu {
                TitlePreviewMenu(actions: actions)
            } preview: {
                TitlePreview(content: content)
            }
    }
}

/// The pop-up's options, and its picture below. Each is worked out as the pop-up opens, not for every
/// card as it scrolls by.
struct TitlePreviewMenu: View {
    let actions: () -> [TitlePreviewAction]

    var body: some View {
        ForEach(actions()) { action in
            Button(action.title, systemImage: action.systemImage, action: action.perform)
        }
    }
}

private struct TitlePreview: View {
    let content: () -> TitlePreviewContent
    var body: some View { TitlePreviewCard(content: content()) }
}

/// The preview: the picture with rounded corners, and the caption under it, on a dark platter.
///
/// The platter's colour runs to every edge, with no corners of its own, so the system's rounded
/// clip is the only outline. A preview with its own corners or a clear margin showed a second,
/// mismatched outline inside the system's.
struct TitlePreviewCard: View {
    let content: TitlePreviewContent
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.displayScale) private var displayScale

    private var portrait: Bool { content.artworkAspect < 1 }
    private var regular: Bool { sizeClass == .regular }
    /// A poster grows to about one and a half times its size; a still is about as wide as its card.
    private var artworkWidth: CGFloat {
        portrait ? (regular ? 220 : 180) : (regular ? 360 : 300)
    }
    private var artworkHeight: CGFloat { (artworkWidth / max(content.artworkAspect, 0.3)).rounded() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            artwork
                .frame(width: artworkWidth, height: artworkHeight)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            caption
        }
        .padding(14)
        .frame(width: artworkWidth + 28, alignment: .leading)
        .background(Color(white: 0.15))
        .environment(\.colorScheme, .dark)
    }

    private var artwork: some View {
        let size = ArtworkDecodeSize(width: artworkWidth, height: artworkHeight, scale: displayScale)
        return ZStack {
            Color(white: 0.2)
            if let fallback = content.fallbackArtwork, fallback != content.artwork {
                TitlePreviewPicture(url: fallback, size: size)
            }
            if let artwork = content.artwork {
                TitlePreviewPicture(url: artwork, size: size)
            }
        }
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let kicker = content.kicker, !kicker.isEmpty {
                Text(kicker.uppercased()).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Text(content.title).font(portrait ? .title3 : .subheadline.weight(.medium)).foregroundStyle(
                .white
            )
            .lineLimit(2)
            if !content.detailLine.isEmpty {
                Text(content.detailLine).font(portrait ? .title3 : .subheadline)
                    .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }
}

/// A picture that shows nothing until it's ready, so the one under it shows in the meantime. The
/// shared artwork view draws a loading placeholder, which would cover the fallback. The card's
/// picture is usually already decoded, so it shows at once, without a fade.
private struct TitlePreviewPicture: View {
    let url: String
    let size: ArtworkDecodeSize?

    var body: some View {
        CachedArtworkImage(url: DownloadFiles.artworkURL(url), decodeSize: size) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear
            }
        }
    }
}
