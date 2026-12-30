import SwiftUI
import WidgetKit

struct ContinueWatchingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "continue-watching", provider: ShelfProvider(section: .continueWatching)) {
            PlaybackShelfView(entry: $0, style: .continueWatching).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Continue Watching")
        .description("Resume where you left off.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryCircular,
            .accessoryRectangular, .accessoryInline,
        ])
        .contentMarginsDisabled()
    }
}

struct UpNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "up-next", provider: ShelfProvider(section: .upNext)) {
            PlaybackShelfView(entry: $0, style: .upNext).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Up Next")
        .description("The next episode of the shows you’re watching.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular,
            .accessoryInline,
        ])
        .contentMarginsDisabled()
    }
}

/// What differs between Continue Watching and Up Next.
struct PlaybackStyle {
    let section: ShelfSection
    let title: String
    let link: WidgetLink.Action
    let empty: ShelfMessage

    static let continueWatching = PlaybackStyle(
        section: .continueWatching, title: "Continue Watching", link: .resume,
        empty: ShelfMessage(
            symbol: "play.rectangle", title: "Nothing in progress", message: "Start watching in Vesper."))
    static let upNext = PlaybackStyle(
        section: .upNext, title: "Up Next", link: .play,
        empty: ShelfMessage(
            symbol: "forward.end", title: "You’re all caught up", message: "New episodes appear here."))
}

struct PlaybackShelfView: View {
    let entry: ShelfEntry
    let style: PlaybackStyle
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var hasBackground

    private var items: [WidgetShelf.Item] { style.section.items(in: entry.shelf) }
    private var empty: ShelfMessage { entry.problem ?? style.empty }

    var body: some View {
        content.placeholder(entry.isPlaceholder)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        default:
            if items.isEmpty {
                EmptyShelf(message: empty)
            } else {
                system
            }
        }
    }

    @ViewBuilder private var system: some View {
        if family == .systemSmall {
            TitleTile(entry: entry, item: items[0])
                // StandBy shows the widget without its background, so the picture needs its own corners.
                .clipShape(RoundedRectangle(cornerRadius: hasBackground ? 0 : 20, style: .continuous))
                .widgetURL(WidgetLink.url(style.link, for: items[0]))
        } else {
            TitleMosaic(entry: entry, items: items, link: style.link)
        }
    }

    // MARK: Lock Screen

    @ViewBuilder private var circular: some View {
        if let item = items.first {
            Gauge(value: item.progress ?? 0) {
                Image(systemName: "play.fill")
            } currentValueLabel: {
                Image(systemName: "play.fill")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetURL(WidgetLink.url(style.link, for: item))
            .accessibilityLabel(WidgetFormat.accessibilityLabel(item, now: entry.date))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: empty.symbol).font(.title3)
            }.accessibilityLabel(empty.title)
        }
    }

    @ViewBuilder private var rectangular: some View {
        if let item = items.first {
            VStack(alignment: .leading, spacing: 1) {
                Text(WidgetFormat.newLabel(item.released, now: entry.date) ?? style.title)
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(item.title).font(.headline).lineLimit(1).widgetAccentable()
                if let label = item.episodeLabel ?? item.subtitle {
                    Text(label).font(.caption).lineLimit(1)
                }
                if let progress = item.progress {
                    ProgressView(value: progress).tint(.primary).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.url(style.link, for: item))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(style.title + ", " + WidgetFormat.accessibilityLabel(item, now: entry.date))
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text(style.title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(empty.title).font(.headline).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var inline: some View {
        if let item = items.first {
            Label(
                [item.title, item.episodeLabel].compactMap { $0 }.joined(separator: " · "),
                systemImage: style.link == .resume ? "play.fill" : "forward.end.fill"
            )
            .widgetURL(WidgetLink.url(style.link, for: item))
        } else {
            Label(empty.title, systemImage: empty.symbol)
        }
    }
}
