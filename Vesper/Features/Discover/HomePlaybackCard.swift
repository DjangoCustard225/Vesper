import SwiftUI
import VesperCore

/// Shared artwork and geometry keep Home's playback rows visually consistent.
struct HomePlaybackCard: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    let subtitle: String
    var progress: Double? = nil
    /// Marks an episode that aired in the past week.
    var isNewEpisode = false
    @State private var presentation: HeroPresentation?

    private var media: MediaItem { presentation?.media ?? item }

    private var revision: String {
        item.key + store.metadataConfigurationRevision
            + store.metadataRevision(for: [store.detailsCacheID(item)])
    }

    var body: some View {
        Color.clear.aspectRatio(1.42, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    // The title is laid over the art, so once it's ready the art switches to a
                    // backdrop without a printed title, already loaded, keeping the old one until then.
                    Artwork(
                        url: presentation?.textlessBackdropURL ?? item.background ?? item.poster,
                        retainsPreviousImage: true,
                        // A backdrop that's gone gives way to the poster, cropped to fit.
                        fallback: item.poster ?? ArtworkFallback.poster(for: item)
                    )
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .overlay(alignment: .leading) {
                        if let presentation {
                            artworkTitle(presentation)
                                .frame(
                                    width: geometry.size.width * 0.62,
                                    height: geometry.size.height * 0.4,
                                    alignment: .leading
                                )
                                .padding(.leading, 18).padding(.bottom, 20)
                        }
                    }
                }
            }
            .overlay {
                // A frosted strip behind the caption: the card's art, blurred once and cached with
                // its fade baked in. A live material and mask redraw on every frame of a scroll.
                GeometryReader { geometry in
                    let height = max(geometry.size.height, 1)
                    BlurredArtwork(
                        url: DownloadFiles.artworkURL(
                            presentation?.textlessBackdropURL ?? item.background ?? item.poster),
                        amount: 0.06,
                        wash: BlurWash(
                            aspect: geometry.size.width / height, fade: (1 - 64 / height, 1), saturation: 1.2,
                            dim: 0.25)
                    )
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay(alignment: .bottomLeading) {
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
            .overlay(alignment: .topLeading) {
                if isNewEpisode {
                    Text("New Episode").font(.caption.weight(.bold)).foregroundStyle(.black)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.white, in: .capsule)
                        .padding(12)
                        .accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                    .white.opacity(0.16), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .containerRelativeFrame(.horizontal) { width, _ in
                min(360, max(220, width * 0.615))
            }
            .task(id: revision) {
                let credentialRevision = store.metadataConfigurationRevision
                let prepared = await HeroPresentation.prepare(item, store: store, textlessBackdrop: true)
                guard !Task.isCancelled, credentialRevision == store.metadataConfigurationRevision else {
                    return
                }
                presentation = prepared
            }
    }

    @ViewBuilder private func artworkTitle(_ presentation: HeroPresentation) -> some View {
        if let image = presentation.titleImage {
            image.resizable().scaledToFit().shadow(color: .black.opacity(0.4), radius: 4, y: 2)
        } else {
            Text(media.name).font(.title2.weight(.heavy)).lineLimit(3).minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.65), radius: 6, y: 2)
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
