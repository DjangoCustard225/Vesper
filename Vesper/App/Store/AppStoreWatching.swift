import SwiftUI
import VesperCore

/// What has been watched, and keeping it in step with Trakt and SIMKL.
extension AppStore {
    func isWatched(_ item: MediaItem, episode: Episode? = nil) -> Bool {
        history.isWatched(item, episode: episode)
    }

    func setWatched(_ watched: Bool, for item: MediaItem, episode: Episode? = nil) {
        let revision = trakt.connectionRevision
        let simklRevision = simkl.connectionRevision
        let simklConnected = simkl.isConnected
        let saved = history.setWatched(watched, for: item, episode: episode)
        let change = TraktHistoryChange(
            media: item, videoID: episode?.watchHistoryID(for: item), action: watched ? .watched : .unwatched)
        Task {
            guard await saved.value else { return }
            if simklConnected, simklRevision == simkl.connectionRevision {
                simkl.setWatched(watched, media: item, videoID: episode?.watchHistoryID(for: item))
                Task { await simkl.synchronize(history: history, force: true) }
            }
            if revision == trakt.connectionRevision { trakt.enqueue(change, history: history) }
        }
        userDataChanged()
    }

    /// Marking a show unwatched forgets every episode of it, so that asks first. The rest is done at once.
    func setWatchedAskingFirst(_ watched: Bool, for item: MediaItem) {
        if !watched, item.type == "series" {
            showToForget = item
        } else {
            markWatched(watched, item)
        }
    }

    /// From a poster's own menu, so its tick comes and goes with an animation.
    func markWatched(_ watched: Bool, _ item: MediaItem) {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.45, bounce: 0.3)) {
            setWatched(watched, for: item)
        }
    }

    /// Where marking something here is sent to as well, by name.
    var syncedService: String? {
        switch activeTrackingService {
        case .trakt where trakt.isConnected && trakt.syncHistory: TrackingService.trakt.title
        case .simkl where simkl.isConnected && simkl.syncWatched: TrackingService.simkl.title
        default: nil
        }
    }

    /// Starts using an account that has just been connected. Signing in again to one that was connected
    /// already leaves the one in use.
    func signedIn(to service: TrackingService, again: Bool) {
        let inUse =
            switch activeTrackingService {
            case .trakt: trakt.isConnected
            case .simkl: simkl.isConnected
            case .none: true
            }
        if activeTrackingService == service || (again && inUse) {
            Task { await resumeTrakt() }
        } else {
            // This brings its history in as well.
            activeTrackingService = service
        }
    }

    func syncSimkl() async { await simkl.synchronize(history: history, force: true) }

    func connectTrakt() { trakt.startSignIn(history: history) }

    func syncTrakt(force: Bool = false) async { await trakt.synchronize(history: history, force: force) }

    /// Checks that the saved Trakt and SIMKL sign-ins still work, so their status is real.
    func verifyTracking() async {
        async let trakt: Void = trakt.verify()
        async let simkl: Void = simkl.verify()
        _ = await (trakt, simkl)
    }

    func resumeTrakt() async {
        if activeTrackingService == .trakt { await trakt.resume(history: history) }
        if activeTrackingService == .simkl { await simkl.synchronize(history: history) }
    }

    func refreshTraktWatchedEpisodes(for item: MediaItem) async {
        if activeTrackingService == .trakt { await trakt.refreshWatchedEpisodes(for: item, history: history) }
        if activeTrackingService == .simkl { await simkl.synchronize(history: history) }
    }

    func disconnectTrakt() async { await trakt.disconnect(history: history) }
    func removeFromContinueWatching(_ item: MediaItem) {
        history.removeFromContinueWatching(for: item)
        userDataChanged()
    }

    func removeFromUpNext(_ show: MediaItem) {
        history.removeFromUpNext(show)
        userDataChanged()
    }

    func recordPlayback(media: MediaItem, video: VideoSelection, update: PlaybackProgressUpdate) {
        history.record(media: media, videoID: video.id, subtitle: video.title, update: update)
        WidgetPublisher.shared.scheduleProgress(store: self)
    }

    func scrobble(_ event: TraktScrobbleEvent, media: MediaItem, videoID: String) {
        trakt.receive(event, media: media, videoID: videoID, history: history)
        simkl.receive(event, media: media, videoID: videoID, history: history)
        BackgroundTime.hold("Vesper playback update") { [trakt, simkl] in
            await trakt.flushScrobbles()
            await simkl.flushScrobbles()
        }
    }

    func flushWatchProgress() async { await history.flush() }
}
