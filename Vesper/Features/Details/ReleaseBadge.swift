import Foundation
import VesperCore

/// Works out a series' label: "New Season", "New Show" or "New Episode" when something aired lately, or
/// "New Season 9 Jul" when one is coming.
///
/// Every episode's date is read for it, which a long show has hundreds of, and the page is drawn many
/// times as it fills in, so the last answer is kept.
@MainActor final class ReleaseBadge {
    private var episodes: [Episode]?
    private var recent: String?

    /// `nextSeason` is the day the next season starts, if TMDB knows.
    func text(for episodes: [Episode], nextSeason: String?) -> String? {
        if episodes != self.episodes {
            recent = Self.recentRelease(in: episodes)
            self.episodes = episodes
        }
        return recent ?? Self.comingSeason(nextSeason)
    }

    private static let day: TimeInterval = 86_400

    private static func recentRelease(in episodes: [Episode]) -> String? {
        let now = Date()
        let aired = episodes.compactMap { episode -> (episode: Episode, date: Date)? in
            guard let date = date(episode.released), date <= now else { return nil }
            return (episode, date)
        }
        guard let latest = aired.max(by: { $0.date < $1.date }) else { return nil }
        let age = now.timeIntervalSince(latest.date)
        guard age < 60 * day else { return nil }
        let season = latest.episode.season ?? 0
        let premiere = aired.first { $0.episode.season == season && $0.episode.episode == 1 }
        if let premiere, now.timeIntervalSince(premiere.date) < 60 * day, season > 0 {
            return season == 1 ? "New Show" : "New Season"
        }
        return age < 14 * day ? "New Episode" : nil
    }

    private static func comingSeason(_ premiere: String?) -> String? {
        guard let date = date(premiere) else { return nil }
        let wait = date.timeIntervalSinceNow
        guard wait > 0, wait < 365 * day else { return nil }
        // The day is read as GMT, so it is written as GMT too, or it could come out a day early.
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = .gmt
        return "New Season " + date.formatted(style)
    }

    // Kept, as they are used for every episode.
    private static let fractionalDate = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeDate = Date.ISO8601FormatStyle()
    private static let dayDate = Date.ISO8601FormatStyle().year().month().day()

    private static func date(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        if let date = try? fractionalDate.parse(value) { return date }
        if let date = try? wholeDate.parse(value) { return date }
        return try? dayDate.parse(String(value.prefix(10)))
    }
}
