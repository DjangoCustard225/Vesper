import SwiftUI
import VesperCore

/// A tile on the search page: a text-free poster with a name over it, toned in the genre's two colours.
/// Until the picture arrives, or without one, the colours stand by themselves.
struct BrowseTile: View {
    let name: String
    let symbol: String
    let artwork: String?
    /// Nil keeps the picture's own colours.
    let tint: BrowseTint?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.posterWidth) private var posterWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: UIImage?
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    /// A word too long for the tile shrinks to fit; several go on lines of their own.
    private var lines: Int { name.split(separator: " ").count }

    var body: some View {
        Color.clear.aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill().transition(.opacity)
                } else {
                    placeholder
                }
            }
            .overlay {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)], startPoint: UnitPoint(x: 0.5, y: 0.55),
                    endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                Text(name).font(.title3.weight(.semibold)).foregroundStyle(.white)
                    .lineLimit(lines).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
                    .padding(.horizontal, 9).padding(.bottom, 11)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
            .contentShape(shape).pointerLift()
            .task(id: artwork) { await load() }
    }

    private var placeholder: some View {
        LinearGradient(
            colors: tint.map {
                [Color($0.top).mix(with: .black, by: 0.55), Color($0.bottom).mix(with: .black, by: 0.7)]
            }
                ?? [Color(white: 0.24), Color(white: 0.08)], startPoint: .top, endPoint: .bottom
        )
        .overlay {
            Image(systemName: symbol).font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white.opacity(0.35)).accessibilityHidden(true)
        }
    }

    private func load() async {
        guard let url = artwork.flatMap(URL.init(string:)) else { return }
        let size = ArtworkDecodeSize(
            width: posterWidth * 1.3, height: posterWidth * 1.95, scale: displayScale)
        guard let toned = await BrowseTileArtwork.picture(url, size: size, tint: tint), !Task.isCancelled
        else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { picture = toned }
    }
}
