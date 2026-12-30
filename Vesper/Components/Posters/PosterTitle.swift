import SwiftUI

struct PosterTitle: View {
    let name: String
    let logoURL: String?
    var preparedImage: Image? = nil
    var isLoading = false
    var compact = false
    /// The size on a phone's title page, where the artwork leads and the logo only names it.
    var small = false
    var alignment: Alignment = .center
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass

    /// The logo's box: larger where there is room both ways, as on an iPad.
    private var logoSize: CGSize {
        if widthClass == .regular, heightClass == .regular { return CGSize(width: 400, height: 130) }
        if small { return CGSize(width: 232, height: 80) }
        return compact ? CGSize(width: 300, height: 90) : CGSize(width: 340, height: 125)
    }

    var body: some View {
        Group {
            if let preparedImage {
                titleImage(preparedImage)
            } else if isLoading {
                Color.clear.frame(height: logoSize.height)
            } else {
                CachedArtworkImage(url: DownloadFiles.artworkURL(logoURL)) { phase in
                    if let image = phase.image { titleImage(image) } else { fallbackTitle }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isHeader)
    }

    private func titleImage(_ image: Image) -> some View {
        // Sit the logo on the bottom of its box, so the gap to the content below is the same
        // for wide, short logos and tall ones.
        image.resizable().scaledToFit().frame(
            maxWidth: logoSize.width, maxHeight: logoSize.height,
            alignment: Alignment(horizontal: alignment.horizontal, vertical: .bottom)
        )
        .bakedShadow(color: .black.opacity(0.65), radius: 12, y: 4)
    }

    private var fallbackTitle: some View {
        Text(name)
            .font(.system(compact || small ? .title : .largeTitle, design: .default, weight: .heavy))
            .tracking(-0.8).multilineTextAlignment(alignment.horizontal == .leading ? .leading : .center)
            .lineLimit(compact ? 2 : 3)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white).bakedShadow(color: .black.opacity(0.65), radius: 12, y: 4)
            .frame(maxWidth: 480, alignment: alignment)
    }
}
