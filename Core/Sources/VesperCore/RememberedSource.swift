import Foundation

/// Enough to recognise a source again in a fresh list, and nothing that could play it. Links and
/// add-on addresses can carry account keys, so only fingerprints of them are kept.
public struct RememberedSource: Codable, Equatable, Sendable {
    /// An indexer's own ID for the release, which is not private.
    public let release: String?
    private let releaseTitle: String?
    private let provider: String?
    private let identity: String
    private let link: String?
    private let name: String?
    private let file: String?
    private let details: String?
    /// The first line of the details, the release's name. The rest can hold changing numbers, such as
    /// how many people are sharing it.
    private let headline: String?

    public init(_ option: StreamOption) {
        let source = option.source
        func mark(_ value: String?) -> String? {
            value.flatMap { $0.isEmpty ? nil : ResponseCache.fingerprint($0) }
        }
        release = option.nzbRelease?.id
        releaseTitle = option.nzbRelease?.title
        provider = mark(option.provider?.id)
        identity = option.id
        link = mark((source.url ?? source.externalUrl ?? source.nzbUrl).flatMap(StreamPolicy.stableURL))
        name = mark(source.name)
        let hints = source.behaviorHints
        file = mark(
            hints?.filename.map { "\($0)|\(hints?.videoSize ?? 0)|\(source.fileIdx ?? -1)" })
        let text = source.description ?? source.title
        details = mark(text.map { "\($0)|\(source.fileIdx ?? -1)" })
        headline = mark(
            text?.split(whereSeparator: \.isNewline).first.map { "\($0)|\(source.fileIdx ?? -1)" })
    }

    /// The indexer release itself, which can be fetched by its ID without searching for it again.
    public var nzbRelease: NZBRelease? {
        guard let release, let releaseTitle else { return nil }
        return NZBRelease(id: release, title: releaseTitle)
    }

    /// The same source in `options`, or nil if it's gone or can't be told apart from another. Only the
    /// add-on it came from is looked at, unless `anyAddon` allows the same file from another.
    public func match(in options: [StreamOption], anyAddon: Bool = false) -> StreamOption? {
        if let release { return options.first { $0.nzbRelease?.id == release } }
        let all = options.filter { $0.nzbRelease == nil }.map { ($0, RememberedSource($0)) }
        let own = all.filter { $0.1.provider == provider }
        if let same = own.first(where: { $0.1.identity == identity }) { return same.0 }
        // The same name and size is the same file, so when it is listed twice either will do. An add-on
        // may rename a source, for one once it is cached, or have been set up again at a new address.
        if file != nil {
            for listed in anyAddon ? [own, all] : [own] {
                let copies = listed.filter { $0.1.file == file }
                if let copy = copies.first(where: { $0.1.name == name }) ?? copies.first { return copy.0 }
            }
            return nil
        }
        // With no file named, only a single match is safe.
        let signs: [(RememberedSource) -> Bool] = [
            { link != nil && $0.link == link && $0.name == name },
            { details != nil && $0.details == details && $0.name == name },
            { headline != nil && $0.headline == headline && $0.name == name },
        ]
        for sign in signs {
            let found = own.filter { $0.1.file == nil && sign($0.1) }
            if found.count == 1 { return found[0].0 }
        }
        return nil
    }
}

/// The source last used for each video, for the most recent ones.
public struct RememberedSources: Codable, Sendable {
    private struct Entry: Codable, Sendable {
        let source: RememberedSource
        let savedAt: Date
    }
    private static let limit = 400
    /// Kept under every ID the video goes by, as watch history matches them: a title page can know it by
    /// its TMDB ID and Continue Watching by its IMDb one.
    private var entries: [String: Entry] = [:]

    public init() {}

    private static func names(_ media: MediaItem, _ videoID: String) -> [String] {
        let part = media.type == "movie" ? "" : WatchRecord.episodeKey(for: videoID) ?? videoID
        return MediaIdentity.aliases(media).map { $0 + "|" + part } + [media.type + ":" + videoID]
    }

    public func source(for media: MediaItem, videoID: String) -> RememberedSource? {
        Self.names(media, videoID).compactMap { entries[$0] }.max { $0.savedAt < $1.savedAt }?.source
    }

    /// Returns whether anything changed.
    public mutating func remember(
        _ source: RememberedSource, for media: MediaItem, videoID: String, now: Date = Date()
    ) -> Bool {
        let names = Self.names(media, videoID)
        guard names.contains(where: { entries[$0]?.source != source }) else { return false }
        for name in names { entries[name] = Entry(source: source, savedAt: now) }
        if entries.count > Self.limit {
            let oldest = entries.sorted { $0.value.savedAt < $1.value.savedAt }
            for (name, _) in oldest.prefix(entries.count - Self.limit) { entries[name] = nil }
        }
        return true
    }

    public mutating func forget(_ media: MediaItem, videoID: String) -> Bool {
        let count = entries.count
        for name in Self.names(media, videoID) { entries[name] = nil }
        return entries.count != count
    }
}
