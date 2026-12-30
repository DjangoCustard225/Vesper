import UsenetEngine
import VesperCore

extension UsenetEpisodeTarget {
    /// What to look for in a release to find this episode, or nil without its season and number.
    init?(_ episode: Episode?) {
        guard let episode, let season = episode.season, let number = episode.episode else { return nil }
        self.init(season: season, episode: number, airDate: episode.released.map { String($0.prefix(10)) })
    }
}
