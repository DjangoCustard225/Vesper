import SwiftUI
import VesperCore

/// Shared artwork and geometry keep Home's playback rows visually consistent.
struct HomePlaybackCard: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    let subtitle: String
    let progress: Double?
    /// Marks an episode that aired in the past week.
    let isNewEpisode: Bool
    @State private var prepared: CardPresentation?
    @Environment(\.posterWidth) private var posterWidth

    init(item: MediaItem, subtitle: String, progress: Double? = nil, isNewEpisode: Bool = false) {
        self.item = item
        self.subtitle = subtitle
        self.progress = progress
        self.isNewEpisode = isNewEpisode
        _prepared = State(initialValue: CardPresentation.last(for: item))
    }

    private var presentation: HeroPresentation? { prepared?.presentation }
    private var media: MediaItem { presentation?.media ?? item }

    /// The title is laid over the art, so once it's ready the art switches to a backdrop without a
    /// printed title, already loaded, keeping the old one until then.
    private var artwork: String? { presentation?.textlessBackdropURL ?? item.background ?? item.poster }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Color.clear.aspectRatio(1.42, contentMode: .fit)
            .overlay { picture }
            .overlay { captionWash }
            .overlay(alignment: .bottomLeading) { caption }
            .overlay(alignment: .topLeading) { if isNewEpisode { newEpisodeLabel } }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
            .contentShape(shape)
            .containerRelativeFrame(.horizontal) { width, _ in
                // About three across an upright iPad.
                posterWidth > Design.posterWidth ? 290 : min(360, max(220, width * 0.615))
            }
            .task(id: CardPresentation.request(for: item, store: store)) {
                if let next = await CardPresentation.next(after: prepared, for: item, store: store) {
                    prepared = next
                }
            }
    }

    private var picture: some View {
        GeometryReader { geometry in
            let size = geometry.size
            Artwork(url: artwork, retainsPreviousImage: true)
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .leading) {
                    if let presentation {
                        artworkTitle(presentation)
                            .frame(width: size.width * 0.62, height: size.height * 0.4, alignment: .leading)
                            .padding(.leading, 18).padding(.bottom, 20)
                    }
                }
        }
    }

    /// A frosted strip behind the caption: the card's art, blurred once and cached with its fade baked
    /// in. A live material and mask redraw on every frame of a scroll.
    private var captionWash: some View {
        GeometryReader { geometry in
            let height = max(geometry.size.height, 1)
            BlurredArtwork(
                url: DownloadFiles.artworkURL(artwork), amount: 0.06,
                wash: BlurWash(
                    aspect: geometry.size.width / height, fade: (1 - 64 / height, 1), saturation: 1.2,
                    dim: 0.25))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var caption: some View {
        HStack(spacing: 7) {
            Image(systemName: "play.fill").font(.system(size: 13, weight: .semibold))
            if let progress { CapsuleProgress(value: progress).frame(width: 34) }
            Text(subtitle).font(.subheadline.weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 32)
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 14).padding(.bottom, 14)
    }

    private var newEpisodeLabel: some View {
        Text("New Episode").font(.caption.weight(.bold)).foregroundStyle(.black)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(.white, in: .capsule)
            .padding(12)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func artworkTitle(_ presentation: HeroPresentation) -> some View {
        if let image = presentation.titleImage {
            image.resizable().scaledToFit().bakedShadow(color: .black.opacity(0.4), radius: 4, y: 2)
        } else {
            Text(media.name).font(.title2.weight(.heavy)).lineLimit(3).minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading).foregroundStyle(.white)
                .bakedShadow(color: .black.opacity(0.65), radius: 6, y: 2)
        }
    }
}

/// The ⋯ button in a playback card's corner, with the options a long press shows.
struct PlaybackCardOptions<Options: View>: View {
    let name: String
    @ViewBuilder let options: Options

    var body: some View {
        Menu {
            options
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white.opacity(0.8)).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.trailing, 6).padding(.bottom, 1)
            .accessibilityLabel("Options for \(name)")
    }
}
