import SwiftUI
import WidgetKit

enum WidgetLayout {
    /// The gap around and between pictures.
    static let gap: CGFloat = 6
    /// Follows the widget's own corners, a gap further in.
    static let corners = RoundedRectangle(cornerRadius: 18, style: .continuous)
}

/// One title, as on Vesper's Home: the picture fills the tile, with the title's logo and a short line on it.
struct TitleTile: View {
    let entry: ShelfEntry
    let item: WidgetShelf.Item

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let padding = min(18, max(12, size.height * 0.08))
            Artwork(image: entry.image(item.backdropImage ?? item.posterImage))
                .overlay(alignment: .bottom) { WidgetInk.shade.view.frame(height: size.height * 0.75) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        title.frame(
                            maxWidth: min(200, size.width * 0.72), maxHeight: min(64, size.height * 0.32),
                            alignment: .bottomLeading)
                        TitleCaption(item: item)
                    }
                    .padding(padding)
                }
                .overlay(alignment: .topLeading) {
                    if let new = WidgetFormat.newLabel(item.released, now: entry.date) {
                        Badge(text: new).padding(padding - 2)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WidgetFormat.accessibilityLabel(item, now: entry.date))
    }

    @ViewBuilder private var title: some View {
        if let logo = entry.image(item.logoImage) {
            Image(uiImage: logo).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFit()
        } else {
            Text(item.title).font(.headline.weight(.heavy)).foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
        }
    }
}

/// How far along a title is and what's left, or the episode to play. Nothing for a title not started.
private struct TitleCaption: View {
    let item: WidgetShelf.Item

    var body: some View {
        if let caption = item.caption {
            HStack(spacing: 6) {
                if let progress = item.progress {
                    ProgressLine(value: progress).frame(width: 30)
                } else {
                    Image(systemName: "play.fill").font(.caption2)
                }
                Text(caption).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// Up to five titles side by side, edge to edge, the first one largest. A single title fills the widget.
struct TitleMosaic: View {
    let entry: ShelfEntry
    let items: [WidgetShelf.Item]
    let link: WidgetLink.Action
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if items.count == 1 {
            link(to: items[0])
        } else {
            tiles.padding(WidgetLayout.gap)
        }
    }

    @ViewBuilder private var tiles: some View {
        switch family {
        case .systemMedium:
            row(items.prefix(2))
        case .systemExtraLarge:
            HStack(spacing: WidgetLayout.gap) {
                tile(items[0])
                if items.count >= 5 {
                    VStack(spacing: WidgetLayout.gap) {
                        row(items[1...2])
                        row(items[3...4])
                    }
                } else {
                    column(items.dropFirst().prefix(2))
                }
            }
        default:
            VStack(spacing: WidgetLayout.gap) {
                tile(items[0])
                row(items.dropFirst().prefix(2))
            }
        }
    }

    private func row(_ items: ArraySlice<WidgetShelf.Item>) -> some View {
        HStack(spacing: WidgetLayout.gap) {
            ForEach(items, id: \.key) { tile($0) }
        }
    }

    private func column(_ items: ArraySlice<WidgetShelf.Item>) -> some View {
        VStack(spacing: WidgetLayout.gap) {
            ForEach(items, id: \.key) { tile($0) }
        }
    }

    private func tile(_ item: WidgetShelf.Item) -> some View {
        link(to: item).clipShape(WidgetLayout.corners)
            .overlay { WidgetLayout.corners.strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
    }

    private func link(to item: WidgetShelf.Item) -> some View {
        OpenButton(url: WidgetLink.url(link, for: item)) { TitleTile(entry: entry, item: item) }
    }
}
