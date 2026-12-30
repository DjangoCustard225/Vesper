import Foundation
import VesperCore

/// What the download screens ask for.
extension DownloadManager {
    func enqueue(media: MediaItem, video: VideoSelection, option: StreamOption) async throws {
        try await schedule { try await self.add(media: media, video: video, option: option) }.value
    }

    private func add(media: MediaItem, video: VideoSelection, option: StreamOption) async throws {
        let live = media.type == "tv" || media.behaviorHints?.isLive == true
        if !DownloadPolicy.supportsUsenet(option.source, live: live) {
            _ = try DownloadPolicy.url(for: option.source, live: live)
        }
        if !writable { await recover() }
        guard writable else { throw DownloadFailure.unreadable }
        var record = DownloadRecord(
            media: media, videoID: video.id, subtitle: video.title, episode: video.episode,
            source: option.source, providerID: option.provider?.id, fetchedAt: option.fetchedAt)
        record.httpParallel =
            !DownloadPolicy.supportsUsenet(option.source) && HTTPDownloadOptions.shared.parallel
        record.detailArtwork = MediaIdentity.aliases(media).compactMap { detailArtworkSnapshots[$0] }.first
        for raw in record.artworkURLs {
            if let url = localArtwork(raw, record: record) { record.artwork[raw] = url.lastPathComponent }
        }
        if let existing = records.first(where: { $0.duplicates(record) }) {
            if existing.phase == .failed || existing.phase == .paused { await resume(existing.id) }
            return
        }
        var proposed = library
        proposed.records.append(record)
        guard await commit(proposed) else { throw DownloadFailure.unreadable }
        requestBackground()
        resumeArtwork()
        await drive()
    }

    func setCellular(_ enabled: Bool) {
        submit {
            var proposed = self.library
            proposed.allowsCellular = enabled
            guard await self.commit(proposed) else { return }
            for record in self.records where record.phase.isActive {
                self.policyPauses.insert(record.id)
                await self.pause(record.id)
            }
            await self.drive()
        }
    }

    func requestPause(_ id: UUID) { submit { await self.pause(id) } }
    func requestResume(_ id: UUID) { submit { await self.resume(id) } }
    func requestRemove(_ ids: Set<UUID>) { submit { await self.remove(ids) } }
    func pause(_ id: UUID) async {
        guard let record = records.first(where: { $0.id == id }), record.phase != .completed else { return }
        guard let task = tasks[id] else {
            if DownloadPolicy.supportsUsenet(record.source) || record.httpParallel == true,
                let preparation = preparations[id]
            {
                guard record.phase != .pausing else { return }
                guard
                    await change(
                        id,
                        {
                            $0.phase = .pausing
                            $0.receivedBytes = progress(for: record).bytes
                        })
                else { return }
                preparation.cancel()
                return
            }
            let automatic = policyPauses.remove(id) != nil
            guard
                await change(
                    id,
                    {
                        $0.phase = automatic ? .queued : .paused
                        $0.receivedBytes = progress(for: record).bytes
                    })
            else { return }
            preparations[id]?.cancel()
            preparations[id] = nil
            await drive()
            return
        }
        guard record.phase != .pausing, await change(id, { $0.phase = .pausing }) else { return }
        let key = DownloadTaskKey(id: id, attempt: record.attempt)
        Task {
            let data = await task.cancelByProducingResumeData()
            self.submit { await self.paused(key, data: data) }
        }
    }

    func paused(_ key: DownloadTaskKey, data: Data?) async {
        guard let record = matching(key), [.pausing, .paused, .queued].contains(record.phase) else { return }
        if let receipt = await storage.stagedReceipt(key) {
            await finished(key, receipt: receipt)
            return
        }
        tasks[key.id] = nil
        httpActivity[key.id] = nil
        httpWaiting.remove(key.id)
        let auto = policyPauses.remove(key.id) != nil
        _ = await change(key.id) {
            if let data { $0.resumeData = data }
            $0.receivedBytes = progress(for: record).bytes
            $0.phase = auto ? .queued : (record.phase == .queued ? .queued : .paused)
            $0.message = record.message == DownloadFailure.storage.localizedDescription ? record.message : nil
        }
        await drive()
    }

    private func resume(_ id: UUID) async {
        guard let record = records.first(where: { $0.id == id }), [.paused, .failed].contains(record.phase)
        else { return }
        _ = await change(id) {
            $0.phase = .queued
            $0.message = nil
            $0.retryCount = 0
            $0.retryAt = nil
            $0.httpResumeRecoveries = 0
            $0.httpAuthRetries = 0
        }
        requestBackground()
        await drive()
    }
    private func remove(_ ids: Set<UUID>) async {
        guard protectedIDs.isDisjoint(with: ids) else {
            error = "Close playback or the share sheet before removing these downloads."
            return
        }
        let selected = records.filter { ids.contains($0.id) }
        // Acquire a deletion lease before awaiting storage so a new presenter cannot open these files.
        removing.formUnion(ids)
        defer { removing.subtract(ids) }
        do {
            library = try await storage.remove(ids, from: library)
            for record in selected {
                tasks.removeValue(forKey: record.id)?.cancel()
                let preparation = preparations.removeValue(forKey: record.id)
                preparation?.cancel()
                Task {
                    await preparation?.value
                    try? FileManager.default.removeItem(at: UsenetDownloadTransfer.directory(record.id))
                    try? SecureStorage.delete(.archivePassword(record.id))
                    try? FileManager.default.removeItem(at: DownloadFiles.httpDirectory(record.id))
                    // The pieces it left behind still counted until now.
                    self.submit { self.disk = await self.storage.diskState() }
                }
                httpActivity[record.id] = nil
                httpWaiting.remove(record.id)
                progressValues[record.id] = nil
                lastCheckpoint[record.id] = nil
                policyPauses.remove(record.id)
            }
            disk = await storage.diskState()
            await drive()
        } catch { self.error = "These downloads could not be removed. Their files have been preserved." }
    }

    func selectUsenetFile(_ id: UUID, name: String) {
        submit {
            guard let record = self.records.first(where: { $0.id == id }),
                record.usenetFiles?.contains(name) == true
            else { return }
            guard
                await self.change(
                    id,
                    {
                        $0.usenetSelectedFile = name
                        $0.usenetFiles = nil
                    })
            else { return }
            await self.resume(id)
        }
    }

    func setArchivePassword(_ id: UUID, password: String) {
        submit {
            guard self.records.contains(where: { $0.id == id && $0.usenetNeedsPassword == true }) else {
                return
            }
            do { try SecureStorage.save(password, for: .archivePassword(id)) } catch {
                self.error = error.localizedDescription
                return
            }
            guard await self.change(id, { $0.usenetNeedsPassword = nil }) else { return }
            await self.resume(id)
        }
    }

    func pauseAll() {
        submit {
            for record in self.records where record.phase == .queued || record.phase.isActive {
                await self.pause(record.id)
            }
        }
    }

    func resumeAll() {
        submit {
            for record in self.records
            where record.phase == .paused && record.usenetNeedsPassword != true && record.usenetFiles == nil {
                await self.resume(record.id)
            }
        }
    }

    func reorder(_ ids: [UUID]) {
        submit {
            var proposed = self.library
            let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
            proposed.records.sort { (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max) }
            _ = await self.commit(proposed)
        }
    }
}
