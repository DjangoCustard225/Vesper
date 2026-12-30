import Darwin
import Foundation
import VesperCore

/// What the player keeps of a video in temporary files, and clearing it.
///
/// The engine deletes a video's files as it stops. This makes sure of it: files it couldn't delete, or that
/// were left when the app was closed or crashed mid-video, would otherwise take up gigabytes for days.
enum StreamingCacheFiles {
    /// The engine's folders. Each video has one of its own inside.
    private static let folders = ["aether-segments", "aether-software-packets"]
    /// The file a video's folder is held by for as long as it's in use. The system lets go of it when the
    /// app that held it ends, however it ends.
    private static let marker = "session.lock"

    /// Nil when it can't be read.
    static func freeSpace() -> Int64? {
        let home = URL(filePath: NSHomeDirectory())
        return try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    /// Deletes every video's files but those of one still open, such as in Picture in Picture.
    static func clearLeftovers() async {
        await Task.detached(priority: .utility) {
            let manager = FileManager.default
            for folder in folders {
                let folder = manager.temporaryDirectory.appending(path: folder)
                let videos = try? manager.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.creationDateKey])
                for video in videos ?? [] { deleteUnlessInUse(video) }
            }
        }.value
    }

    /// The engine finishes the piece it is on before it deletes a video, so it is given a moment, and the
    /// app some time to do this in when it is left straight after the video.
    @MainActor static func clearAfterVideo() {
        BackgroundTime.hold("Vesper video files") {
            for delay in [2, 8] {
                try? await Task.sleep(for: .seconds(delay))
                await clearLeftovers()
            }
        }
    }

    private static func deleteUnlessInUse(_ video: URL) {
        let handle = open(video.appending(path: marker).path, O_RDONLY | O_CLOEXEC)
        guard handle >= 0 else {
            // One that is just being made has no marker yet.
            let made = try? video.resourceValues(forKeys: [.creationDateKey]).creationDate
            if made.map({ $0.timeIntervalSinceNow < -60 }) ?? true { remove(video) }
            return
        }
        defer { close(handle) }
        // Held here until it's gone, so nothing starts using it meanwhile.
        if flock(handle, LOCK_EX | LOCK_NB) == 0 { remove(video) }
    }

    private static func remove(_ video: URL) { try? FileManager.default.removeItem(at: video) }
}
