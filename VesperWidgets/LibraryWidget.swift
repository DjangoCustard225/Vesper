import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Configuration

/// What the shelf widget shows: Library, Continue Watching, Up Next or one of the first Home catalogs.
struct ShelfSource: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Shelf"
    static let defaultQuery = ShelfSourceQuery()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    static let library = ShelfSource(id: "library", title: "Library")
    static let continueWatching = ShelfSource(id: "continue-watching", title: "Continue Watching")
    static let upNext = ShelfSource(id: "up-next", title: "Up Next")

    /// The fixed shelves, then the catalogs Vesper last published.
    static func all(in shelf: WidgetShelf = .load()) -> [ShelfSource] {
        [.library, .continueWatching, .upNext]
            + shelf.catalogs.map { ShelfSource(id: "catalog:" + $0.id, title: $0.title) }
    }
}

struct ShelfSourceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ShelfSource] {
        let all = ShelfSource.all()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [ShelfSource] { ShelfSource.all() }

    func defaultResult() async -> ShelfSource? { .library }
}

enum ShelfArtwork: String, AppEnum {
    case posters
    case backdrops

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Artwork"
    static let caseDisplayRepresentations: [ShelfArtwork: DisplayRepresentation] = [
        .posters: "Posters", .backdrops: "Backdrops",
    ]
}

struct ShelfConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Shelf"
    static let description = IntentDescription("Choose what the widget shows and how.")

    @Parameter(title: "Show") var source: ShelfSource?
    @Parameter(title: "Artwork", default: .posters) var artwork: ShelfArtwork

    init() {}
}

struct ConfiguredShelfProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShelfEntry { .placeholder }

    func snapshot(for configuration: ShelfConfiguration, in context: Context) async -> ShelfEntry {
        let entry = entry(for: configuration)
        return context.isPreview && ShelfContent(entry: entry).items.isEmpty
            ? configured(.placeholder, configuration) : entry
    }

    func timeline(for configuration: ShelfConfiguration, in context: Context) async -> Timeline<ShelfEntry> {
        // Vesper reloads the widget whenever the shelf changes.
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    private func entry(for configuration: ShelfConfiguration) -> ShelfEntry {
        configured(.load(), configuration)
    }

    private func configured(_ entry: ShelfEntry, _ configuration: ShelfConfiguration) -> ShelfEntry {
        var entry = entry
        entry.sourceID = configuration.source?.id ?? ShelfSource.library.id
        entry.artwork = configuration.artwork
        return entry
    }
}

// MARK: - Widget

struct LibraryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "library", intent: ShelfConfiguration.self, provider: ConfiguredShelfProvider()
        ) {
            ShelfView(entry: $0).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Shelf")
        .description("Your library, a Discover catalog, or what you’re watching. Edit the widget to choose.")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

/// The items and links for the configured source.
struct ShelfContent {
    let items: [WidgetShelf.Item]
    let link: WidgetLink.Action
    /// Set when the chosen catalog is no longer on Vesper's Home screen.
    let missing: Bool

    init(entry: ShelfEntry) {
        let shelf = entry.shelf
        switch entry.sourceID {
        case ShelfSource.continueWatching.id:
            (items, link, missing) = (shelf.continueWatching, .resume, false)
        case ShelfSource.upNext.id:
            (items, link, missing) = (shelf.upNext, .play, false)
        case let id where id.hasPrefix("catalog:"):
            let catalog = shelf.catalogs.first { "catalog:" + $0.id == id }
            (items, link, missing) = (catalog?.items ?? [], .title, catalog == nil)
        default:
            (items, link, missing) = (shelf.library, .title, false)
        }
    }
}

private struct ShelfView: View {
    let entry: ShelfEntry
    @Environment(\.widgetFamily) private var family

    private var content: ShelfContent { ShelfContent(entry: entry) }

    var body: some View {
        Group {
            if content.items.isEmpty {
                EmptyShelf(message: empty)
            } else if entry.artwork == .backdrops {
                TitleMosaic(entry: entry, items: content.items, link: content.link)
            } else {
                posters(rows: family == .systemMedium ? 1 : 2, columns: family == .systemExtraLarge ? 6 : 3)
            }
        }
        .placeholder(entry.isPlaceholder)
    }

    private var empty: ShelfMessage {
        if let problem = entry.problem { return problem }
        if content.missing {
            return ShelfMessage(
                symbol: "square.stack.3d.up.slash", title: "Catalog unavailable",
                message: "It’s no longer in Vesper’s Discover tab. Edit the widget to choose another.")
        }
        switch content.link {
        case .resume: return PlaybackStyle.continueWatching.empty
        case .play: return PlaybackStyle.upNext.empty
        case .title:
            return entry.sourceID == ShelfSource.library.id
                ? ShelfMessage(
                    symbol: "rectangle.stack", title: "Your library is empty",
                    message: "Save titles in Vesper."
                )
                : ShelfMessage(
                    symbol: "rectangle.stack", title: "Nothing here yet",
                    message: "Open Vesper to load this catalog.")
        }
    }

    /// Posters edge to edge, each filling its share of the widget.
    private func posters(rows: Int, columns: Int) -> some View {
        VStack(spacing: WidgetLayout.gap) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: WidgetLayout.gap) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < content.items.count {
                            OpenButton(url: WidgetLink.url(content.link, for: content.items[index])) {
                                PosterCard(entry: entry, item: content.items[index])
                            }
                        } else {
                            Color.clear
                        }
                    }
                }
            }
        }
        .padding(WidgetLayout.gap)
    }
}

private struct PosterCard: View {
    let entry: ShelfEntry
    let item: WidgetShelf.Item

    var body: some View {
        Artwork(image: entry.image(item.posterImage ?? item.backdropImage), fallback: item.title)
            .overlay(alignment: .bottom) { ProgressLine(value: item.progress).padding(12) }
            .clipShape(WidgetLayout.corners)
            .overlay { WidgetLayout.corners.strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetFormat.accessibilityLabel(item, now: entry.date))
    }
}
