import Foundation
import VesperCore

/// Clears out what Vesper no longer needs, by itself and out of sight. It never touches the library,
/// watch history, downloads, add-ons or accounts, only things that are fetched again when needed.
@MainActor enum CacheMaintenance {
    private nonisolated static let day: TimeInterval = 24 * 3600
    private static let sweepInterval = 3 * day
    private static let pictureInterval = 30 * day
    private static let sweptKey = "cacheLastSwept", picturesKey = "cachePicturesLastCleared"
    /// Below this much free space, saved pictures go straight away.
    private nonisolated static let lowSpace: Int64 = 1_000_000_000

    /// Cleans if it's time, or if the device is short of space. Call it once the screen is idle.
    static func runIfDue(now: Date = Date()) async {
        // The player keeps parts of the video in temporary files.
        guard !PlaybackAudioOwnership.isActive else { return }
        let defaults = UserDefaults.standard
        func isDue(_ key: String, every interval: TimeInterval) -> Bool {
            guard let last = defaults.object(forKey: key) as? Date, last <= now else {
                // A new install has nothing to clear yet: start counting from today.
                defaults.set(now, forKey: key)
                return false
            }
            return now.timeIntervalSince(last) >= interval
        }
        let sweeps = isDue(sweptKey, every: sweepInterval)
        let picturesAreOld = isDue(picturesKey, every: pictureInterval)
        if sweeps {
            defaults.set(now, forKey: sweptKey)
            await Task.detached(priority: .utility) { sweep() }.value
        }
        // They are downloaded again as they're next seen, so the monthly clear waits for Wi-Fi.
        let isShort = await Task.detached(priority: .utility) { isShortOfSpace() }.value
        guard isShort || (picturesAreOld && NetworkRecovery.shared.isUnmetered) else { return }
        defaults.set(now, forKey: picturesKey)
        await ArtworkDataClient.shared.clearSavedPictures()
    }

    /// The person cleared everything in Settings, so the next clean can wait its full turn.
    static func clearedByHand(now: Date = Date()) {
        UserDefaults.standard.set(now, forKey: sweptKey)
        UserDefaults.standard.set(now, forKey: picturesKey)
    }

    private nonisolated static func sweep() {
        let manager = FileManager.default
        let caches = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // Titles and catalogs are never shown once a week old, but their files stayed.
        // What was read off a poster stays true, and is costly to work out again.
        CacheSweep.removeFiles(in: caches.appending(path: "VesperMetadata"), olderThan: 7 * day, deep: true) {
            !$0.path.contains("/DetailPosters/")
        }
        // Left behind when the app was closed mid-way: fetched subtitles, the player's working files, and
        // pieces of a download that were never put in place.
        let temporary = manager.temporaryDirectory
        CacheSweep.removeFiles(in: temporary.appending(path: "VesperSubDL"), olderThan: day)
        CacheSweep.removeFiles(in: temporary, olderThan: day) { url in
            let name = url.lastPathComponent
            return name.hasPrefix("aether") || UUID(uuidString: name) != nil
        }
    }

    private nonisolated static func isShortOfSpace() -> Bool {
        let home = URL(filePath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage else { return false }
        return free > 0 && free < lowSpace
    }
}
