import Foundation
import VesperCore

/// Pictures saved with downloads, so they show offline.
extension DownloadManager {
    func resumeArtwork() {
        guard recovered, canTransfer else { return }
        for record in records {
            for raw in record.artworkURLs {
                guard localArtwork(raw, record: record) == nil, artworkTasks[raw] == nil,
                    let url = try? AddonURL.http(raw)
                else { continue }
                artworkTasks[raw] = Task { [weak self] in
                    do {
                        let data = try await ArtworkDataClient.shared.data(for: url, priority: .prefetch)
                        try Task.checkCancellation()
                        self?.submit { await self?.saveArtwork(data, raw: raw) }
                    } catch { self?.submit { self?.artworkTasks[raw] = nil } }
                }
            }
        }
    }

    func linkSharedArtwork() async {
        var proposed = library
        var changed = false
        for index in proposed.records.indices {
            let record = proposed.records[index]
            for raw in record.artworkURLs {
                if let url = localArtwork(raw, record: record), record.artwork[raw] != url.lastPathComponent {
                    proposed.records[index].artwork[raw] = url.lastPathComponent
                    changed = true
                }
            }
        }
        if changed { _ = await commit(proposed) }
    }

    private func saveArtwork(_ data: Data, raw: String) async {
        defer { artworkTasks[raw] = nil }
        let ids = Set(records.filter { $0.artworkURLs.contains(raw) }.map(\.id))
        guard !ids.isEmpty else { return }
        let name = UUID().uuidString + ".image"
        do {
            try await storage.storeArtwork(data, name: name)
            var proposed = library
            for index in proposed.records.indices where ids.contains(proposed.records[index].id) {
                proposed.records[index].artwork[raw] = name
            }
            _ = await commit(proposed)
            disk = await storage.diskState()
        } catch {
            // Missing artwork is retried on foreground or connectivity changes.
        }
    }

    func rememberDetailArtwork(_ artwork: DetailArtwork, for media: MediaItem) {
        guard !artwork.urls.isEmpty else { return }
        if detailArtworkSnapshots.count > 1200 { detailArtworkSnapshots.removeAll() }
        for alias in MediaIdentity.aliases(media) { detailArtworkSnapshots[alias] = artwork }
        submit {
            var proposed = self.library
            var changed = false
            for index in proposed.records.indices where proposed.records[index].media.isSameTitle(as: media) {
                if proposed.records[index].detailArtwork != artwork {
                    proposed.records[index].detailArtwork = artwork
                    changed = true
                }
            }
            if changed, await self.commit(proposed) { self.resumeArtwork() }
        }
    }

    func offlineDetailArtwork(for media: MediaItem) -> DetailArtwork {
        guard let record = completed.first(where: { $0.media.isSameTitle(as: media) }),
            let artwork = record.detailArtwork
        else { return DetailArtwork() }
        return artwork.mappingURLs { self.localArtwork($0, record: record)?.absoluteString }
    }

    func offlineMedia(_ record: DownloadRecord) -> MediaItem {
        var media = record.media
        media.poster = localArtwork(record.media.poster, record: record)?.absoluteString
        media.background = localArtwork(record.media.background, record: record)?.absoluteString
        return media
    }

    func localArtwork(_ raw: String?, record: DownloadRecord) -> URL? {
        guard let raw else { return nil }
        if let name = record.artwork[raw], disk.artwork.contains(name) {
            return DownloadFiles.artwork.appending(path: name)
        }
        guard let name = records.lazy.compactMap({ $0.artwork[raw] }).first(where: disk.artwork.contains)
        else { return nil }
        return DownloadFiles.artwork.appending(path: name)
    }
}
