import SwiftUI
import WidgetKit

/// Artwork from the shared container, or a titled tile when it hasn't downloaded.
struct Artwork: View {
    let image: UIImage?
    var fallback: String? = nil

    var body: some View {
        picture.contentShape(Rectangle())
    }

    @ViewBuilder private var picture: some View {
        if let image {
            // An opaque base under the picture. Over a clear base, taps on the picture missed the
            // enclosing Link and only launched Vesper; the solid fallback tile never had that problem.
            Color(white: 0.16).overlay {
                // Keeps the real picture when the Home Screen uses tinted or clear icons. The accented
                // modes redraw it in the accent colour, which turns posters white in clear mode.
                Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor)
                    .scaledToFill()
            }
            // Links ignore taps on a bare image, so a near-invisible solid layer makes it tappable. It
            // is only here: over text, Clear mode drew it as a lighter band behind each entry.
            .overlay { Rectangle().fill(Color.black.opacity(0.01)) }
            .clipped()
        } else {
            ZStack {
                // See-through rather than grey: Clear and tinted Home Screens would paint grey solid white.
                Color.white.opacity(0.16)
                if let fallback {
                    Text(fallback).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center).lineLimit(3).padding(6)
                }
            }
        }
    }
}

/// Opens Vesper at `url` when its content is tapped. A `Button(intent: OpenURLIntent)` did nothing at
/// all on device, so this is a `Link`; `Artwork` makes posters tappable.
struct OpenButton<Label: View>: View {
    let url: URL
    @ViewBuilder let label: Label

    var body: some View {
        Link(destination: url) {
            label
        }
    }
}

struct ProgressLine: View {
    let value: Double?

    var body: some View {
        if let value {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.3))
                    Capsule().fill(.white).frame(width: geometry.size.width * max(0.04, min(1, value)))
                        .widgetAccentable()
                }
            }.frame(height: 3)
        }
    }
}

/// A small capsule such as "New · Today".
struct Badge: View {
    let text: String
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        Text(text).font(.caption2.weight(.bold)).foregroundStyle(mode == .fullColor ? .black : .white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background {
                // Outside full colour the text and a white capsule would both turn the same colour.
                if mode == .fullColor {
                    Capsule().fill(.white)
                } else {
                    WidgetInk.black.view.clipShape(Capsule())
                }
            }
    }
}

/// Dark areas drawn as pictures. Clear and tinted Home Screens repaint every shape white, black ones
/// included, so a dark gradient behind white text would hide it. Pictures can keep their own colours.
enum WidgetInk {
    case black
    /// Clear at the top, dark at the bottom.
    case shade

    @ViewBuilder var view: some View {
        Image(uiImage: self == .black ? Self.blackImage : Self.shadeImage)
            .resizable().widgetAccentedRenderingMode(.fullColor)
    }

    private static let blackImage = draw([0.65, 0.65])
    /// Eased, so there is no visible line where it starts.
    private static let shadeImage = draw([0, 0.05, 0.2, 0.45, 0.68, 0.8])

    /// Black at evenly spaced strengths, top to bottom.
    private static func draw(_ strengths: [CGFloat]) -> UIImage {
        let size = CGSize(width: 4, height: 256)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = strengths.map { UIColor(white: 0, alpha: $0).cgColor }
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)
            else { return }
            context.cgContext.drawLinearGradient(
                gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
    }
}

/// What a widget says when it has no titles.
struct ShelfMessage {
    let symbol: String
    let title: String
    let message: String

    static let noSharedStorage = ShelfMessage(
        symbol: "exclamationmark.triangle", title: "Widgets unavailable",
        message: "Vesper was signed without App Groups, which widgets need.")
    static let notOpened = ShelfMessage(
        symbol: "play.rectangle", title: "Open Vesper", message: "Your titles appear here after that.")
}

struct EmptyShelf: View {
    let message: ShelfMessage

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: message.symbol).font(.title2).foregroundStyle(.white.opacity(0.6))
            Text(message.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text(message.message).font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .minimumScaleFactor(0.8)
        .multilineTextAlignment(.center).padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// Redacts sample content so it reads as loading rather than real titles.
    func placeholder(_ isPlaceholder: Bool) -> some View {
        redacted(reason: isPlaceholder ? .placeholder : [])
            // Widgets can't scroll or grow, so the largest text sizes would push titles out.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
