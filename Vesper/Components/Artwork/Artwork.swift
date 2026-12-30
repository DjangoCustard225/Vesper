import SwiftUI
import VesperCore

struct ImmersiveArtworkSource {
    let backdrop: String?
    let poster: String?
    var prefersPoster = false
    /// The poster has the title printed on it, near its foot.
    var posterShowsTitle = false

    var preferred: String? { prefersPoster ? (poster ?? backdrop) : (backdrop ?? poster) }
}

struct Artwork: View {
    let url: String?
    var alignment: Alignment = .center
    var retainsPreviousImage = false
    var decodeSize: ArtworkDecodeSize? = nil

    private var imageURL: URL? { DownloadFiles.artworkURL(url) }

    var body: some View {
        CachedArtworkImage(
            url: imageURL, decodeSize: decodeSize, fadesIn: true, retainsPreviousImage: retainsPreviousImage
        ) {
            phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            case .empty: ArtworkPlaceholder(isLoading: imageURL != nil)
            default: ArtworkPlaceholder()
            }
        }
    }
}

private struct ArtworkPlaceholder: View {
    var isLoading = false
    /// Only for a picture that fills the page. A pulse is redrawn on every frame, and a fast scroll puts
    /// dozens of cards on their way at once.
    var pulses = false

    var body: some View {
        if isLoading {
            // Artwork on its way: a quiet grey that the image fades in over.
            if pulses {
                Rectangle().fill(Design.skeleton).skeletonPulse()
            } else {
                Rectangle().fill(Design.skeleton)
            }
        } else {
            Rectangle().fill(Design.surface.gradient)
                .overlay { Image(systemName: "film").font(.largeTitle).foregroundStyle(.white.opacity(0.18)) }
        }
    }
}

struct ImmersiveArtwork: View {
    let source: ImmersiveArtworkSource
    var isLandscape = false
    var usesPortraitPoster = false
    /// Set to end the poster in a flat panel, which follows this scroll position.
    var panel: ImmersiveScrollOffset? = nil
    var driftsOnScroll = false
    /// A slow Ken Burns zoom while this is the carousel's current page.
    var drifts = false
    /// Height at the bottom where the artwork continues as a blurred, darkened wash behind the
    /// first rows, so the header flows into the page instead of stopping at a black edge.
    var bleed: CGFloat = 0
    @State private var driftScale: CGFloat = 1
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            Group {
                if isLandscape {
                    landscapeArtwork(size: proxy.size)
                } else if usesPortraitPoster {
                    portraitArtwork(size: proxy.size)
                } else if bleed > 0 {
                    bleedingArtwork(size: proxy.size)
                } else {
                    Artwork(url: source.preferred, alignment: .top, retainsPreviousImage: true)
                }
            }
            .scaleEffect(driftScale)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            .clipped()
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 140)
            }
            .overlay {
                if panel != nil {
                    // The panel already darkens the artwork behind the title and buttons.
                } else if usesPortraitPoster && !isLandscape {
                    // A long, eased darkening: legible behind the actions, then a soft smudge of the
                    // artwork's colours that dissolves into the page behind the first rows.
                    // An eased curve that settles into the page's black well before the artwork
                    // ends, so the blurred colours never leave a muddy band above the first rows.
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .clear, location: 0.36),
                            .init(color: Design.background.opacity(0.22), location: 0.48),
                            .init(color: Design.background.opacity(0.46), location: 0.6),
                            .init(color: Design.background.opacity(0.7), location: 0.72),
                            .init(color: Design.background.opacity(0.88), location: 0.83),
                            .init(color: Design.background.opacity(0.97), location: 0.92),
                            .init(color: Design.background, location: 1),
                        ], startPoint: .top, endPoint: .bottom)
                } else if bleed > 0 && !isLandscape {
                    bleedShade(height: proxy.size.height)
                } else {
                    LinearGradient(
                        colors: [.clear, Design.background.opacity(0.35), Design.background],
                        startPoint: .top,
                        endPoint: .bottom)
                }
            }
            .overlay {
                if isLandscape {
                    LinearGradient(
                        colors: [.black.opacity(0.78), .black.opacity(0.28), .clear],
                        startPoint: .leading, endPoint: .trailing)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: drifts, initial: true) { _, drifting in
            if drifting {
                driftScale = 1
                withAnimation(.linear(duration: 14)) { driftScale = 1.08 }
            } else {
                withAnimation(.easeOut(duration: 0.8)) { driftScale = 1 }
            }
        }
    }

    /// The artwork over the header, softening into a blur of its own colours that runs on behind
    /// the rows below.
    private func bleedingArtwork(size: CGSize) -> some View {
        let imageHeight = max(1, size.height - bleed)
        let height = max(size.height, 1)
        // The blur lies over the artwork's lower edge with its fade baked in, rather than the
        // artwork being masked: a mask is redrawn offscreen on every frame of a scroll or swipe.
        return ZStack(alignment: .top) {
            Artwork(url: source.preferred, alignment: .top, retainsPreviousImage: true)
                .frame(width: size.width, height: imageHeight).clipped()
            BlurredArtwork(
                url: DownloadFiles.artworkURL(source.preferred),
                wash: BlurWash(
                    aspect: size.width / height, fade: (imageHeight * 0.7 / height, imageHeight / height),
                    saturation: 0.9, dim: 0.3)
            )
            .frame(width: size.width, height: size.height).clipped()
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    /// Keeps the title and buttons legible over the artwork's lower part, eases off over the wash
    /// behind the first rows, and settles into the page's black at the very end.
    private func bleedShade(height: CGFloat) -> some View {
        let header = max(0, min(1, (height - bleed) / max(height, 1)))
        let below = 1 - header
        return LinearGradient(
            stops: [
                .init(color: Design.background.opacity(0), location: 0),
                .init(color: Design.background.opacity(0), location: header * 0.4),
                .init(color: Design.background.opacity(0.3), location: header * 0.62),
                .init(color: Design.background.opacity(0.58), location: header * 0.84),
                .init(color: Design.background.opacity(0.66), location: header),
                .init(color: Design.background.opacity(0.78), location: header + below * 0.45),
                .init(color: Design.background.opacity(0.93), location: header + below * 0.8),
                .init(color: Design.background, location: 1),
            ], startPoint: .top, endPoint: .bottom)
    }

    private func portraitArtwork(size: CGSize) -> some View {
        let url = DownloadFiles.artworkURL(source.poster ?? source.backdrop)
        // Decode at screen size: an original poster is several times larger than the screen.
        let decodeSize = ArtworkDecodeSize(width: size.width, height: size.height, scale: displayScale)
        HeaderArtworkDecode.last = .portrait(decodeSize)
        return CachedArtworkImage(
            url: url, decodeSize: decodeSize, fadesIn: true, retainsPreviousImage: true
        ) { phase in
            Group { portraitContent(phase: phase, url: url, size: size, decodeSize: decodeSize) }
                .overlay(alignment: .top) {
                    if let panel {
                        // Over a printed title, only once that has been read.
                        let end = min(size.height, size.width * 1.5)
                        // Runs on past the edge the header is cut off at. The two are rounded to pixels
                        // apart, and in the gap a light poster showed as a line that blinked in a scroll.
                        let height = size.height + 4
                        HeaderPanel(
                            url: phase.image == nil ? nil : url, decodeSize: decodeSize,
                            fade: source.posterShowsTitle ? end * 0.88...end : end * 0.5...end * 0.93,
                            height: height
                        )
                        .frame(height: height)
                        .modifier(HeaderPanelMotion(offset: panel, parallax: driftsOnScroll))
                    }
                }
                .preference(
                    key: HeaderArtworkSettledKey.self, value: phase.image != nil || phase.error != nil)
        }.background(Design.background)
    }

    @ViewBuilder private func portraitContent(
        phase: AsyncImagePhase, url: URL?, size: CGSize, decodeSize: ArtworkDecodeSize?
    ) -> some View {
        // The poster's own image, once loaded. Until then the image shown is the previous
        // artwork, usually the backdrop, so it keeps filling the header.
        let poster =
            source.poster == nil
            ? nil : url.flatMap { ArtworkPipeline.shared.cachedImage(for: $0, size: decodeSize) }
        if let image = phase.image {
            if poster == nil {
                image.resizable().scaledToFill()
                    .frame(width: size.width, height: size.height).clipped()
            } else {
                // The sharp poster fades into a blurred continuation of itself, so the
                // description sits on the artwork's own colours, toned down so it reads as the
                // poster's colour, not a second image. The fade is baked into the blur.
                let shape = poster?.size
                let posterHeight = size.width * (shape.map { $0.height / max($0.width, 1) } ?? 1.5)
                let height = max(size.height, 1)
                ZStack(alignment: .top) {
                    // Full width, at the poster's own height, cut off below the header. Sized
                    // to fit the header instead, a wide screen such as an iPad's narrows it.
                    image.resizable().aspectRatio(contentMode: .fill)
                        .frame(width: size.width, height: posterHeight)
                    if panel == nil {
                        BlurredArtwork(
                            url: url,
                            wash: BlurWash(
                                aspect: size.width / height,
                                fade: (posterHeight * 0.7 / height, posterHeight / height),
                                saturation: 0.85, dim: 0.32)
                        )
                        .frame(width: size.width, height: size.height).clipped()
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .top)
            }
        } else {
            ArtworkPlaceholder(isLoading: url != nil && phase.error == nil, pulses: true)
                .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder private func landscapeArtwork(size: CGSize) -> some View {
        let url = DownloadFiles.artworkURL(source.backdrop ?? source.poster)
        let _ = HeaderArtworkDecode.last = .landscape
        CachedArtworkImage(url: url, fadesIn: true, retainsPreviousImage: true) { phase in
            Group { landscapeContent(phase: phase, url: url, size: size) }
                .preference(
                    key: HeaderArtworkSettledKey.self, value: phase.image != nil || phase.error != nil)
        }
    }

    @ViewBuilder private func landscapeContent(phase: AsyncImagePhase, url: URL?, size: CGSize) -> some View {
        if let image = phase.image {
            let dimensions = url.flatMap { ArtworkPipeline.shared.cachedImage(for: $0)?.size }
            let wide =
                source.backdrop != nil && (dimensions.map { $0.width / max($0.height, 1) >= 1.2 } ?? true)
            if wide {
                image.resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
            } else {
                ZStack(alignment: .trailing) {
                    BlurredArtwork(url: url, amount: 0.05).frame(width: size.width, height: size.height)
                        .overlay(.black.opacity(0.55)).clipped()
                    image.resizable().scaledToFit()
                        .frame(width: min(size.width * 0.34, 250), height: size.height * 0.88)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.trailing, max(20, size.width * 0.06))
                }.frame(width: size.width, height: size.height).clipped()
            }
        } else {
            ArtworkPlaceholder(isLoading: url != nil && phase.error == nil, pulses: true)
                .frame(width: size.width, height: size.height)
        }
    }
}

/// True once a title page's header artwork is drawn, or has failed to load, so the page can
/// appear with its picture already in place.
/// How title page headers were last decoded, so a page readied in the background can decode its
/// header the same way before it opens. Kept across launches, so the first page after one is ready too.
@MainActor enum HeaderArtworkDecode: Equatable {
    case portrait(ArtworkDecodeSize?)
    case landscape

    private static let storageKey = "headerArtworkDecode"

    static var last: HeaderArtworkDecode? = stored() {
        didSet {
            guard last != oldValue else { return }
            let value: String? =
                switch last {
                case .portrait(let size?): "\(size.width)x\(size.height)"
                case .landscape: "landscape"
                default: nil
                }
            UserDefaults.standard.set(value, forKey: storageKey)
        }
    }

    private static func stored() -> HeaderArtworkDecode? {
        guard let value = UserDefaults.standard.string(forKey: storageKey) else { return nil }
        if value == "landscape" { return .landscape }
        let sides = value.split(separator: "x").compactMap { Double($0) }
        guard sides.count == 2, let size = ArtworkDecodeSize(width: sides[0], height: sides[1], scale: 1)
        else { return nil }
        return .portrait(size)
    }

    /// Whether a page's header is already decoded the way it would be shown.
    static func isInMemory(_ artwork: DetailArtwork) -> Bool {
        switch last {
        case .portrait(let size):
            guard let url = DownloadFiles.artworkURL(artwork.posterURL ?? artwork.backdropURL) else {
                return false
            }
            return ArtworkPipeline.shared.cachedImage(for: url, size: size) != nil
        case .landscape:
            guard let url = DownloadFiles.artworkURL(artwork.backdropURL ?? artwork.posterURL) else {
                return false
            }
            return ArtworkPipeline.shared.cachedImage(for: url) != nil
        case nil: return false
        }
    }

    /// Decodes a page's header as it would be shown, into the cache it reads first.
    static func prepare(_ artwork: DetailArtwork) async {
        switch last {
        case .portrait(let size):
            guard let url = DownloadFiles.artworkURL(artwork.posterURL ?? artwork.backdropURL) else { return }
            _ = try? await ArtworkPipeline.shared.image(for: url, size: size, priority: .prefetch)
        case .landscape:
            guard let url = DownloadFiles.artworkURL(artwork.backdropURL ?? artwork.posterURL) else { return }
            _ = try? await ArtworkPipeline.shared.image(for: url, priority: .prefetch)
        case nil: break
        }
    }
}

struct HeaderArtworkSettledKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
