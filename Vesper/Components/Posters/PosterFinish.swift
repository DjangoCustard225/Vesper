import SwiftUI
import VesperCore

/// How posters look, corners and outline included. `PictureFinish` draws them.
enum PosterFinish {
    static let outline: CGFloat = 0.18

    /// How every row and grid asks for its posters, so one made ready ahead is the one shown.
    static func size(width: CGFloat, scale: CGFloat) -> ArtworkDecodeSize? {
        ArtworkDecodeSize(
            width: width, height: width * 1.5, scale: scale,
            finish: .poster(corner: PictureFinish.thousandths(Design.posterCornerRadius, of: width)))
    }
}

/// A poster's picture, or its shape while the picture is on its way.
struct PosterPicture: View {
    let url: String?
    let size: ArtworkDecodeSize?
    private let shape = RoundedRectangle(cornerRadius: Design.posterCornerRadius, style: .continuous)

    var body: some View {
        if let size {
            let address = DownloadFiles.artworkURL(url)
            CachedArtworkImage(url: address, decodeSize: size, fadesIn: true) { phase in
                if let image = phase.image {
                    image.resizable()
                } else if address != nil, phase.error == nil {
                    shape.fill(Design.skeleton)
                } else {
                    shape.fill(Design.surface.gradient)
                        .overlay {
                            Image(systemName: "film").font(.largeTitle).foregroundStyle(.white.opacity(0.18))
                        }
                        .overlay { shape.strokeBorder(.white.opacity(PosterFinish.outline), lineWidth: 0.5) }
                }
            }
        } else {
            shape.fill(Design.skeleton)
        }
    }
}
