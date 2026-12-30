import Foundation
import VesperCore

struct PlayerGesturePreferences: Codable, Equatable {
    var holdFor2x = true
    var brightnessSwipe = true
    var volumeSwipe = true
}

/// The audio and subtitle languages the built-in player picks when a video opens, as language codes.
/// Empty leaves the audio as the file has it, and subtitles off.
enum PlaybackLanguagePreferences {
    static let audioKey = "preferredAudioLanguage"
    static let subtitlesKey = "preferredSubtitleLanguage"

    static var audio: String? { value(audioKey) }
    static var subtitles: String? { value(subtitlesKey) }
    /// What subtitles are searched for in, until another language is chosen there.
    static var subtitleSearch: String {
        subtitles ?? Locale.current.language.languageCode?.identifier ?? "en"
    }

    private static func value(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 }
    }
}

enum AppPreferenceStorage {
    private static var defaults: UserDefaults { .standard }

    static func preferredPlayer() -> VideoPlayer {
        VideoPlayer.preferred(storedValue: defaults.string(forKey: "preferredPlayer"))
    }

    static func save(_ player: VideoPlayer) {
        defaults.set(player.rawValue, forKey: "preferredPlayer")
    }

    static func showAllExternalPlayers() -> Bool {
        defaults.bool(forKey: "showAllExternalPlayers")
    }

    static func saveShowAllExternalPlayers(_ visible: Bool) {
        defaults.set(visible, forKey: "showAllExternalPlayers")
    }

    static func showSkipIntro() -> Bool {
        defaults.object(forKey: "showSkipIntro") as? Bool ?? true
    }

    static func saveShowSkipIntro(_ visible: Bool) {
        defaults.set(visible, forKey: "showSkipIntro")
    }

    static func remembersSource() -> Bool {
        defaults.object(forKey: "remembersSource") as? Bool ?? true
    }

    static func saveRemembersSource(_ remembers: Bool) {
        defaults.set(remembers, forKey: "remembersSource")
    }

    static func rememberedSources() -> RememberedSources {
        defaults.data(forKey: "rememberedSources")
            .flatMap { try? JSONDecoder().decode(RememberedSources.self, from: $0) } ?? RememberedSources()
    }

    static func save(_ sources: RememberedSources) {
        if let data = try? JSONEncoder().encode(sources) { defaults.set(data, forKey: "rememberedSources") }
    }

    static func streamingCache() -> StreamingCache {
        defaults.string(forKey: "streamingCache").flatMap(StreamingCache.init(rawValue:)) ?? .automatic
    }

    static func save(_ cache: StreamingCache) { defaults.set(cache.rawValue, forKey: "streamingCache") }

    static func remembersReleaseGroup() -> Bool { defaults.bool(forKey: "remembersReleaseGroup") }

    static func saveRemembersReleaseGroup(_ remembers: Bool) {
        defaults.set(remembers, forKey: "remembersReleaseGroup")
    }

    static func rememberedReleases() -> RememberedReleases {
        defaults.data(forKey: "rememberedReleases")
            .flatMap { try? JSONDecoder().decode(RememberedReleases.self, from: $0) } ?? RememberedReleases()
    }

    static func save(_ releases: RememberedReleases) {
        if let data = try? JSONEncoder().encode(releases) { defaults.set(data, forKey: "rememberedReleases") }
    }

    static func recentSearches() -> RecentSearches {
        defaults.data(forKey: "recentlyOpened")
            .flatMap { try? JSONDecoder().decode(RecentSearches.self, from: $0) } ?? RecentSearches()
    }

    static func save(_ recent: RecentSearches) {
        if let data = try? JSONEncoder().encode(recent) { defaults.set(data, forKey: "recentlyOpened") }
    }

    static func gestures() -> PlayerGesturePreferences {
        defaults.data(forKey: "playerGestures")
            .flatMap { try? JSONDecoder().decode(PlayerGesturePreferences.self, from: $0) }
            ?? PlayerGesturePreferences()
    }

    static func save(_ gestures: PlayerGesturePreferences) {
        if let data = try? JSONEncoder().encode(gestures) { defaults.set(data, forKey: "playerGestures") }
    }

    static func showContinueWatching() -> Bool {
        defaults.object(forKey: "showContinueWatching") as? Bool ?? true
    }

    static func saveContinueWatching(_ visible: Bool) {
        defaults.set(visible, forKey: "showContinueWatching")
    }

    static func setupFinished() -> Bool { defaults.bool(forKey: "setupFinished") }

    static func saveSetupFinished() { defaults.set(true, forKey: "setupFinished") }

    static func removeRetiredPreferences() {
        defaults.removeObject(forKey: "automaticallyOpenLastStream")
        // Recent searches are now the titles opened, not the words typed.
        for key in ["recentSearches", "recentTitles"] { defaults.removeObject(forKey: key) }
        // Folder sync was removed; forget its folder and state.
        for key in [
            "syncFolderBookmark", "syncFolderName", "syncDeviceID", "syncIncludesAddons", "syncLastDate",
        ] {
            defaults.removeObject(forKey: key)
        }
        try? FileManager.default.removeItem(
            at: LibraryStorage.url.deletingLastPathComponent().appending(path: "sync-state.json"))
    }
}
