import SwiftUI

/// The first lines of a description, the last fading into a MORE button when there is more to read,
/// as in the TV app. Tapping anywhere opens the full text.
struct TitleDescription: View {
    let text: String
    var lines = 2
    let action: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var lineHeight: CGFloat = 20
    @State private var shown = CGSize.zero
    @State private var moreWidth: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private var isCut: Bool { fullHeight > shown.height + 1 }

    var body: some View {
        Button(action: action) {
            // Takes the space of the lines shown; the text over it runs on, so the last isn't cut short with
            // an ellipsis.
            Text(text).lineLimit(lines).hidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGSize.self, of: \.size) { shown = $0 }
                .overlay(alignment: .topLeading) {
                    Text(text).textRenderer(
                        LastLineFade(lines: lines, end: isCut ? shown.width - moreWidth - 5 : nil)
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullHeight = $0 }
                }
                .overlay(alignment: .bottomTrailing) { if isCut { more } }
                .font(.subheadline).foregroundStyle(.white.opacity(0.77)).multilineTextAlignment(.leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.card)
        .accessibilityLabel("About. \(text)").accessibilityHint("Opens the full description")
    }

    private var more: some View {
        Text("MORE").font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 1)
            .frame(minHeight: lineHeight + 2)
            .background(Color(.secondarySystemFill), in: .capsule)
            // Level with the line it ends.
            .padding(.bottom, -1).padding(.trailing, 3)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { moreWidth = $0 }
    }
}

/// Draws a text's first lines, the last of them fading out before `end`. Fading the letters themselves
/// keeps them sharp; a mask over the text blurred it.
private struct LastLineFade: TextRenderer {
    let lines: Int
    /// Where the last line has faded out, or `nil` when nothing follows it.
    let end: CGFloat?

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for (index, line) in layout.prefix(lines).enumerated() {
            guard index == lines - 1, let end else {
                context.draw(line)
                continue
            }
            for glyph in line.flatMap({ $0 }) {
                let opacity = min(1, (end - glyph.typographicBounds.rect.midX) / 23)
                guard opacity > 0 else { continue }
                var faded = context
                faded.opacity = opacity
                faded.draw(glyph)
            }
        }
    }
}
