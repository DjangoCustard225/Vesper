import Foundation

/// Whose release of a show is being watched, to find the same one of its next episode.
public struct RememberedRelease: Codable, Equatable, Sendable {
    public let group: String
    public let resolution: String?
    private let traits: Set<String>
    /// Nil when it wasn't given, or was that of a whole season.
    private let size: Int64?
    /// The season pack it was in, and that pack's size.
    private let pack: RememberedSource?
    private let packSize: Int64?
    /// Usenet providers differ in what they still hold: a season can be complete there while its single
    /// episodes are gone, so one isn't taken for the other.
    private let isUsenet: Bool?
    /// Fingerprints of the add-on it came from and of what that called it, as either can be private.
    private let provider: String?
    private let label: String?

    /// Nil when the source doesn't say whose release it is.
    public init?(_ option: StreamOption) {
        guard let name = ReleaseName(option) else { return nil }
        group = name.group
        resolution = name.resolution
        traits = name.traits
        size = EpisodeSize.bytes(of: option, named: name)
        let isPack = ReleaseName.isPack(option)
        pack = isPack ? RememberedSource(option) : nil
        packSize = isPack ? EpisodeSize.total(of: option) : nil
        isUsenet = Self.isUsenet(option)
        provider = Self.provider(of: option)
        label = option.source.name.map(ResponseCache.fingerprint)
    }

    /// "NTb 1080p"
    public var title: String { [group, resolution].compactMap { $0 }.joined(separator: " ") }

    public var isPack: Bool { pack != nil }

    /// The very pack the last episode was in, when it holds this one too. Its ID is all it takes to fetch it
    /// again, without a search.
    public func indexerPack(season: Int?, episode: Int?) -> NZBRelease? {
        guard let release = pack?.nzbRelease, season != nil,
            EpisodeCoverage(release.title).map({ coverage in
                season.map { coverage.includes(season: $0, episode: episode ?? 0) } ?? false
            }) == true
        else { return nil }
        return NZBRelease(id: release.id, title: release.title, size: packSize, isSeasonPack: true)
    }

    /// The same group's release of an episode, at the same resolution and about the same size. Of several,
    /// the one from the same add-on that is most like the last. Only that add-on's count while others are
    /// still answering.
    ///
    /// After a season pack it is that pack again, or else another pack. After a single episode, a pack only
    /// has its turn once every answer is in.
    public func match(
        in options: [StreamOption], season: Int?, episode: Int?, onlySameAddon: Bool = false
    ) -> StreamOption? {
        var best: (option: StreamOption, rank: [Int])?
        let samePack = pack?.match(in: options)?.id
        for option in options {
            guard let name = ReleaseName(option), name.group.lowercased() == group.lowercased(),
                resolution == nil || name.resolution == resolution,
                name.allows(season: season, episode: episode), Self.isReady(option)
            else { continue }
            let isOwn = Self.provider(of: option) == provider
            guard isOwn || !onlySameAddon else { continue }
            let isSameKind = ReleaseName.isPack(option) == isPack
            if !isSameKind, onlySameAddon || (isPack && isUsenet == true && Self.isUsenet(option)) {
                continue
            }
            let found = EpisodeSize.bytes(of: option, named: name)
            if let size, let found, !EpisodeSize.areAlike(size, found) { continue }
            // Seasons differ too much in length for a pack to be left out by its size.
            let known = isPack ? packSize : size, other = isPack ? EpisodeSize.total(of: option) : found
            let rank = [
                option.id == samePack ? 0 : 1, isOwn ? 0 : 1, isSameKind ? 0 : 1,
                name.traits.symmetricDifference(traits).count,
                // One that doesn't say comes after those known to be alike.
                known.map { known in other.map { EpisodeSize.difference(known, $0) } ?? 5 } ?? 0,
                option.source.name.map(ResponseCache.fingerprint) == label ? 0 : 1,
            ]
            // The list's own order decides between equals.
            if best.map({ rank.lexicographicallyPrecedes($0.rank) }) ?? true { best = (option, rank) }
        }
        return best?.option
    }

    private static func provider(of option: StreamOption) -> String? {
        option.nzbRelease != nil ? "nzbfinder" : option.provider.map { ResponseCache.fingerprint($0.id) }
    }

    private static func isUsenet(_ option: StreamOption) -> Bool {
        option.nzbRelease != nil || option.source.nzbUrl != nil
    }

    /// Not one a debrid service would first have to download, or that needs a password.
    private static func isReady(_ option: StreamOption) -> Bool {
        guard option.nzbRelease?.requiresPassword != true else { return false }
        let label = (option.source.name ?? "").lowercased()
        return !["download", "uncached", "\u{23F3}", "\u{2B07}"].contains { label.contains($0) }
    }
}

/// The release last watched of each show, for the most recent ones.
public struct RememberedReleases: Codable, Sendable {
    private struct Entry: Codable, Sendable {
        /// Nil once forgotten, which counts over what is still kept under another of the show's IDs.
        let release: RememberedRelease?
        let savedAt: Date
    }
    private static let limit = 300
    /// Kept under every ID the show goes by, as `RememberedSources` are.
    private var entries: [String: Entry] = [:]

    public init() {}

    public func release(for show: MediaItem) -> RememberedRelease? {
        MediaIdentity.aliases(show).compactMap { entries[$0] }.max { $0.savedAt < $1.savedAt }?.release
    }

    /// Nil forgets the show's, as when it is now watched from a source that names no group. Returns
    /// whether anything changed.
    public mutating func remember(
        _ release: RememberedRelease?, for show: MediaItem, now: Date = Date()
    ) -> Bool {
        guard self.release(for: show) != release else { return false }
        for name in MediaIdentity.aliases(show) { entries[name] = Entry(release: release, savedAt: now) }
        if entries.count > Self.limit {
            let oldest = entries.sorted { $0.value.savedAt < $1.value.savedAt }
            for (name, _) in oldest.prefix(entries.count - Self.limit) { entries[name] = nil }
        }
        return true
    }
}
