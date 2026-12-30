import Foundation
import VesperCore

/// Finished files: finding, protecting and sharing them.
extension DownloadManager {
    func fileURL(_ record: DownloadRecord) -> URL? {
        guard let name = record.fileName, DownloadPolicy.safeName(name), let size = disk.media[name],
            size > 0,
            record.phase != .completed || size == record.receivedBytes
        else { return nil }
        return DownloadFiles.media.appending(path: name)
    }

    func validatedURL(_ record: DownloadRecord) async -> URL? { await storage.file(record) }
    func candidates(media: MediaItem, video: VideoSelection) -> [DownloadRecord] {
        records.filter {
            var candidate = $0
            if candidate.phase == .failed, candidate.message == DownloadFailure.missing.localizedDescription {
                candidate.phase = .completed
            }
            return DownloadPlayback.matches(
                candidate, media: media, videoID: video.id, episode: video.episode)
        }
    }

    /// The download of exactly this film or episode. One still on its way comes before a finished copy.
    func record(for media: MediaItem, video: VideoSelection) -> DownloadRecord? {
        let matches = records.filter { record in
            // The playback match only counts finished files; ask it about this one as if finished.
            var candidate = record
            candidate.phase = .completed
            return DownloadPlayback.matches(
                candidate, media: media, videoID: video.id, episode: video.episode)
        }
        return matches.first { $0.phase != .completed } ?? matches.first
    }

    func protect(_ ids: Set<UUID>) { fileLeases.acquire(ids) }
    func unprotect(_ ids: Set<UUID>) { fileLeases.release(ids) }
    func acquire(_ id: UUID) -> Bool {
        guard !removing.contains(id), records.contains(where: { $0.id == id && $0.phase == .completed })
        else { return false }
        protect([id])
        return true
    }

    func export(_ record: DownloadRecord) async throws -> URL { try await storage.export(record) }
    func finishExport(_ url: URL) { submit { await self.storage.finishExport(url) } }
}
