import CryptoKit
import Foundation
import VesperCore

struct WidgetArtworkJob: Sendable {
    let file: String
    let url: URL
    let size: ArtworkDecodeSize?
    /// Saved as a PNG, which a logo needs to be see-through.
    let isTransparent: Bool
}

/// A title's logo and a backdrop without a printed title, as Home's cards show it.
struct WidgetLook: Sendable {
    var logoURL: String?
    var backdropURL: String?

    /// The looks a saved shelf already has.
    static func saved(in shelf: WidgetShelf) -> [String: WidgetLook] {
        var looks: [String: WidgetLook] = [:]
        for item in shelf.continueWatching + shelf.upNext where item.logoURL != nil {
            looks[item.key] = WidgetLook(logoURL: item.logoURL, backdropURL: item.plainBackdropURL)
        }
        return looks
    }
}

/// The shelf built from Vesper's current data, and the artwork files it refers to.
@MainActor
struct WidgetShelfContents {
    static let continueWatchingLimit = 6
    static let upNextLimit = 6
    static let shelfLimit = 12
    static let catalogLimit = 4
    /// Backdrops are only drawn for the first items of a poster shelf.
    static let shelfBackdropLimit = 6

    /// File names by picture, as the same hundred or so are asked for each time.
    private static var files: [String: String] = [:]

    private(set) var shelf = WidgetShelf()
    /// Artwork by file name.
    private(set) var artwork: [String: WidgetArtworkJob] = [:]

    private let looks: [String: WidgetLook]

    /// `upNext` is nil until it has loaded, which keeps the episodes in `previous`.
    init(
        store: AppStore, upNext: [UpNextFeedController.Item]?, previous: WidgetShelf,
        looks: [String: WidgetLook]
    ) {
        self.looks = looks
        if store.showContinueWatching {
            for record in store.continueWatching.prefix(Self.continueWatchingLimit) {
                shelf.continueWatching.append(item(for: record))
            }
        }
        if let upNext {
            for next in upNext.prefix(Self.upNextLimit) { shelf.upNext.append(item(for: next, store: store)) }
        } else {
            shelf.upNext = previous.upNext
        }
        shelf.library = items(store.library.items)

        let presentation = store.catalogPresentation
        let rows = presentation.rows.filter { !$0.items.isEmpty }.prefix(Self.catalogLimit)
        // Home catalogs only load in the foreground, so until they do the last ones are kept,
        // unless no catalogs are enabled at all.
        if rows.isEmpty, !presentation.availableCatalogs.isEmpty {
            shelf.catalogs = previous.catalogs
        } else {
            for row in rows {
                shelf.catalogs.append(
                    WidgetShelf.Catalog(id: row.id, title: row.title, items: items(row.items)))
            }
        }
    }

    private mutating func item(for record: WatchRecord) -> WidgetShelf.Item {
        var value = item(record.media, backdrop: true, poster: true)
        let episode = record.episodeKey?.split(separator: ":").compactMap { Int($0) }
        if let episode, episode.count == 2 {
            value.season = episode[0]
            value.episode = episode[1]
            value.episodeLabel = "S\(episode[0]) · E\(episode[1])"
        }
        value.subtitle = Self.subtitle(record, label: value.episodeLabel)
        value.caption = record.resumeLabel
        value.progress = record.duration > 0 ? min(1, record.elapsed / record.duration) : nil
        value.updatedAt = record.updatedAt
        return value
    }

    private mutating func item(for next: UpNextFeedController.Item, store: AppStore) -> WidgetShelf.Item {
        var value = item(next.media, backdrop: true, poster: true)
        value.season = next.episode.season
        value.episode = next.episode.episode
        value.episodeLabel = next.episode.season == nil ? nil : next.episode.label
        value.caption = value.episodeLabel
        value.subtitle = [value.episodeLabel, next.episode.title ?? next.episode.name]
            .compactMap { $0 }.joined(separator: " · ")
        value.released = UpNext.releaseDate(of: next.episode)
        value.updatedAt =
            store.watchProgress.records.filter { $0.media.isSameTitle(as: next.media) }
            .map(\.updatedAt).max()
        return value
    }

    private mutating func items(_ items: [MediaItem]) -> [WidgetShelf.Item] {
        var values: [WidgetShelf.Item] = []
        for (index, media) in items.prefix(Self.shelfLimit).enumerated() {
            values.append(item(media, backdrop: index < Self.shelfBackdropLimit, poster: true))
        }
        return values
    }

    private mutating func item(_ media: MediaItem, backdrop: Bool, poster: Bool) -> WidgetShelf.Item {
        let look = backdrop ? looks[media.key] : nil
        return WidgetShelf.Item(
            id: media.id, type: media.type, title: media.name,
            backdropImage: backdrop
                ? file(look?.backdropURL ?? media.background ?? media.poster, as: .backdrop) : nil,
            posterImage: poster ? file(media.poster, as: .poster) : nil,
            logoImage: file(look?.logoURL, as: .logo), logoURL: look?.logoURL,
            plainBackdropURL: look?.backdropURL, posterURL: media.poster, key: media.key)
    }

    /// Pictures widgets show, at the size their largest tile needs. The name is part of the file's, so a
    /// new size gets a new one.
    private enum Picture: String {
        case backdrop = "wide-440", poster = "poster-120", logo

        var size: ArtworkDecodeSize? {
            switch self {
            case .backdrop: ArtworkDecodeSize(width: 440, height: 248, scale: 2)
            case .poster: ArtworkDecodeSize(width: 120, height: 180, scale: 3)
            case .logo: nil
            }
        }
    }

    private mutating func file(_ source: String?, as picture: Picture) -> String? {
        guard let source, let url = URL(string: source) else { return nil }
        let name = source + "|" + picture.rawValue
        let file: String
        if let known = Self.files[name] {
            file = known
        } else {
            let digest = SHA256.hash(data: Data(name.utf8))
            file =
                digest.prefix(12).map { String(format: "%02x", $0) }.joined()
                + (picture == .logo ? ".png" : ".jpg")
            if Self.files.count >= 1000 { Self.files = [:] }
            Self.files[name] = file
        }
        artwork[file] = WidgetArtworkJob(
            file: file, url: url, size: picture.size, isTransparent: picture == .logo)
        return file
    }

    /// Episode title for shows, time left for movies.
    private static func subtitle(_ record: WatchRecord, label: String?) -> String? {
        guard let label else { return record.media.type == "movie" ? remaining(record) : record.subtitle }
        // Older records store the label in front of the episode title.
        var title = record.subtitle ?? ""
        if title.hasPrefix(label) { title = String(title.dropFirst(label.count)) }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
        return title.isEmpty ? label : label + " · " + title
    }

    private static func remaining(_ record: WatchRecord) -> String? {
        let seconds = record.duration - record.elapsed
        guard record.duration > 0, seconds >= 60 else { return nil }
        let minutes = Int(seconds / 60)
        return (minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m") + " left"
    }
}
