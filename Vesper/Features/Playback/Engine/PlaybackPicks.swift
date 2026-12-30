import VesperCore

/// The speed, audio and subtitles picked by hand in the player. Those for the show watched last are kept
/// while Vesper is open, so its next episode plays the same way.
struct PlaybackPicks {
    /// A track as another episode's file can have it, where its number means nothing.
    struct Track {
        let language: String?
        let name: String

        /// The language to look for, unless the file doesn't say.
        var preference: String? { language.flatMap { $0.isEmpty || $0 == "und" ? nil : $0 } }

        /// Whether it is this very track, such as the commentary and not only one in the same language.
        func isSame(name: String, language: String?) -> Bool {
            self.name == name && self.language == language
        }
    }

    enum Subtitles {
        case off
        case track(Track)
    }

    var speed: Float = 1
    /// Nil leaves these to the languages in Settings.
    var audio: Track?
    var subtitles: Subtitles?

    var audioLanguages: [String] {
        [audio?.preference, PlaybackLanguagePreferences.audio].compactMap { $0 }
    }

    /// Empty for none.
    var subtitleLanguages: [String] {
        switch subtitles {
        case .off: []
        case .track(let track): [track.preference, PlaybackLanguagePreferences.subtitles].compactMap { $0 }
        case nil: [PlaybackLanguagePreferences.subtitles].compactMap { $0 }
        }
    }

    // MARK: - From one episode to the next

    @MainActor private static var latest: (show: MediaItem, picks: PlaybackPicks)?

    @MainActor static func kept(for media: MediaItem?) -> PlaybackPicks {
        guard let media, let latest, latest.show.isSameTitle(as: media) else { return PlaybackPicks() }
        return latest.picks
    }

    @MainActor func keep(for media: MediaItem?) {
        guard let media, media.type == "series" else { return }
        Self.latest = (media, self)
    }
}
