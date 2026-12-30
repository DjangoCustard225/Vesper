import SwiftUI
import VesperCore

/// A row of numbered posters, each with its genre on a dark foot under the picture.
struct GenreChartShelf: View {
    let items: [MediaItem]
    @Environment(\.displayScale) private var displayScale
    @Environment(\.posterWidth) private var width

    var body: some View {
        let size = ArtworkDecodeSize(width: width, height: width * 1.5, scale: displayScale)
        ScrollView(.horizontal) {
            LazyHStack(spacing: Design.posterSpacing) {
                ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                    NavigationLink {
                        TitlePage(item: item)
                    } label: {
                        GenreChartCard(item: item, rank: index + 1, width: width, decodeSize: size)
                    }
                    .buttonStyle(.menuCard).pointerLift()
                    .modifier(MediaContextMenu(item: item))
                }
            }
        }
        .snapsToCards(margin: Design.pageMargin, stride: width + Design.posterSpacing)
        .scrollIndicators(.hidden).appScrollEdges()
        .prefetchArtwork(
            NetworkRecovery.shared.prefetchReach > 0
                ? items.compactMap { $0.poster.flatMap(ArtworkURL.http) } : [], size: size)
    }
}

private struct GenreChartCard: View {
    let item: MediaItem
    let rank: Int
    let width: CGFloat
    let decodeSize: ArtworkDecodeSize?
    private let shape = RoundedRectangle(cornerRadius: Design.posterCornerRadius, style: .continuous)
    /// Room for the genre under the whole poster, whose own title is often right at its foot.
    private static let foot: CGFloat = 26

    private var genre: String { item.genres?.first.map(TMDBGenreName.short) ?? item.typeLabel }

    var body: some View {
        let url = DownloadFiles.artworkURL(item.poster), poster = width * 1.5, height = poster + Self.foot
        CachedArtworkImage(url: url, decodeSize: decodeSize, fadesIn: true) { phase in
            ZStack(alignment: .top) {
                Design.surface
                if let image = phase.image {
                    image.resizable().scaledToFill().frame(width: width, height: poster).clipped()
                    HeaderPanel(
                        url: url, decodeSize: decodeSize, fade: poster * 0.86...poster, height: height)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Text(rank.formatted()).font(.system(size: 27, weight: .bold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [.white, .white.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                )
                .bakedShadow(color: .black.opacity(0.6), radius: 5, y: 1)
                .padding(.leading, 8).padding(.top, 5)
        }
        .overlay(alignment: .bottom) {
            Text(genre).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                .padding(.horizontal, 6).padding(.bottom, 9)
        }
        .frame(width: width, height: height).clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Number \(rank), \(item.name)")
        .accessibilityValue([item.typeLabel, genre].joined(separator: ", "))
    }
}
