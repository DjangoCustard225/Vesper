import Foundation
import VesperCore

/// What the player's Cast and Related sections show. They come after the rest, as they need a connection.
struct PlaybackExtras {
    var people: [PersonReference] = []
    var related: [MediaItem] = []
}

/// What the player's Info and Episodes sections show about the video playing.
struct PlaybackTitle {
    let media: MediaItem
    /// The episode playing, of a series.
    var episode: Episode?
    var runtimeMinutes: Int?
    /// Such as "TV-MA".
    var certification: String?
    /// The rest of its season, in order, with the one playing among them.
    var episodes: [Episode] = []
    var watched: Set<String> = []
    /// Pictures kept with downloads, by episode.
    var savedPictures: [String: String] = [:]

    var description: String? {
        [episode?.overview, media.description].compactMap { $0 }.first { !$0.isEmpty }
    }

    var picture: String? { episode.flatMap(picture) ?? media.background ?? media.poster }

    func picture(of episode: Episode) -> String? { savedPictures[episode.id] ?? episode.thumbnail }

    /// "S2 · E1 · 53 min · TV-MA · Drama", or for a movie "2014 · 2 hr, 49 min · PG-13 · Adventure".
    var facts: String {
        let minutes = episode?.runtimeMinutes ?? runtimeMinutes ?? 0
        let isNumbered = episode?.season != nil && episode?.episode != nil
        let first =
            episode == nil
            ? media.releaseInfo.map { String($0.prefix { $0.isNumber }) } : isNumbered ? episode?.label : nil
        return [first, minutes > 0 ? Self.length(minutes) : nil, certification, media.genres?.first]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func length(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

extension AppStore {
    func playbackTitle(
        for media: MediaItem, video: VideoSelection, knownEpisodes: [Episode], details: MetadataEnrichment?
    ) async -> PlaybackTitle {
        var details = details
        if details == nil, hasMetadata(for: media) { details = try? await enrichedMetadata(for: media) }
        var title = PlaybackTitle(
            media: details?.applying(to: media) ?? media, runtimeMinutes: details?.runtimeMinutes,
            certification: details?.information?.certification)
        let known = knownEpisodes + (media.videos ?? [])
        guard
            let current = UpNext.currentEpisode(
                media: media, videoID: video.id, episode: video.episode, knownEpisodes: known)
        else { return title }
        var season: [Episode] = []
        if let details, let number = current.season {
            season = (try? await episodes(for: media, details: details, season: number)) ?? []
        }
        if season.isEmpty { season = known.filter { $0.season == current.season } }
        title.show(season, playing: current) { isWatched(media, episode: $0) }
        return title
    }

    /// The people in a title and others like it. Nothing without a connection.
    func playbackExtras(for media: MediaItem, details: MetadataEnrichment? = nil) async -> PlaybackExtras {
        guard downloads.networkAvailable, hasMetadata(for: media) else { return PlaybackExtras() }
        var details = details
        if details == nil { details = try? await enrichedMetadata(for: media) }
        guard let details else { return PlaybackExtras() }
        return PlaybackExtras(
            people: TitlePeople(details).leading, related: Array(await related(to: details).prefix(20)))
    }

    /// For a download, which plays without a connection: only the episodes that are downloaded too.
    func playbackTitle(for record: DownloadRecord) -> PlaybackTitle {
        var media = downloads.offlineMedia(record)
        media.poster = media.poster ?? record.media.poster
        media.background = media.background ?? record.media.background
        var title = PlaybackTitle(media: media)
        guard let current = record.episode else { return title }
        let saved = downloads.completed.filter {
            $0.media.isSameTitle(as: record.media) && $0.episode?.season == current.season
        }
        for record in saved {
            guard let episode = record.episode else { continue }
            title.savedPictures[episode.id] =
                downloads.localArtwork(episode.thumbnail, record: record)?.absoluteString
        }
        title.show(saved.compactMap(\.episode), playing: current) {
            isWatched(record.media, episode: $0)
        }
        return title
    }
}

extension PlaybackTitle {
    fileprivate mutating func show(
        _ season: [Episode], playing current: Episode, isWatched: (Episode) -> Bool
    ) {
        var seen = Set<Int>()
        episodes = season.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }
            .filter { episode in episode.episode.map { seen.insert($0).inserted } ?? false }
        // The season's own entry has the picture and description a saved one can lack.
        episode = episodes.first { $0.episode == current.episode } ?? current
        watched = Set(episodes.filter(isWatched).map(\.id))
    }
}
