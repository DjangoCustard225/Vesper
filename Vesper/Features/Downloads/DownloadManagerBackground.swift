import UIKit
import UsenetEngine
import VesperCore

/// Keeping downloads going, or stopping them safely, as Vesper leaves the screen.
extension DownloadManager {
    var canExecuteInProcess: Bool { !appBackground || background.isGranted }
    private func backgroundItems() -> [DownloadBackgroundItem] {
        records.map { record in
            let value = progressValues[record.id]
            return DownloadBackgroundItem(
                id: record.id, title: record.media.name, phase: record.phase,
                bytes: value?.bytes ?? record.receivedBytes, total: value?.total ?? record.expectedBytes,
                work: value?.work, message: record.message, speed: value?.currentSpeed ?? 0)
        }
    }

    func refreshBackground(force: Bool = false) {
        background.update(items: backgroundItems(), force: force)
    }

    func requestBackground() {
        guard !appBackground else { return }
        background.request(items: backgroundItems())
    }

    var isDownloadingFromUsenet: Bool {
        records.contains { $0.phase.isActive && DownloadPolicy.supportsUsenet($0.source) }
    }

    func reserveUsenetPlayback(_ token: UUID) async throws {
        let running = try await schedule {
            self.usenetPlaybackReservation = token
            let running = self.preparations.filter { id, _ in
                self.records.contains { $0.id == id && DownloadPolicy.supportsUsenet($0.source) }
            }.map(\.value)
            await self.drive()
            return running
        }.value
        for task in running { await task.value }
        try Task.checkCancellation()
    }

    func releaseUsenetPlayback(_ token: UUID) {
        submit {
            guard self.usenetPlaybackReservation == token else { return }
            self.usenetPlaybackReservation = nil
            await self.drive()
        }
    }

    func stopBackgroundDownloads() async {
        let workers: [Task<Void, Never>] =
            (try? await schedule {
                self.backgroundStopping = true
                self.policyPauses.removeAll()
                self.retryWake?.cancel()
                self.retryWake = nil
                let selected = self.records.filter { $0.phase == .queued || $0.phase.isActive }
                let selectedIDs = Set(selected.map(\.id))
                var proposed = self.library
                for index in proposed.records.indices
                where selectedIDs.contains(proposed.records[index].id) {
                    proposed.records[index].phase = .paused
                    proposed.records[index].receivedBytes = self.progress(for: proposed.records[index]).bytes
                    proposed.records[index].message = "Paused. Resume to continue."
                }
                if !(await self.commit(proposed)) {
                    // Stop must still take effect if storage is full. Recovery pauses interrupted jobs.
                    self.library = proposed
                }
                var workers: [Task<Void, Never>] = []
                for record in selected {
                    if let worker = self.preparations.removeValue(forKey: record.id) {
                        workers.append(worker)
                        worker.cancel()
                    }
                    if let task = self.tasks.removeValue(forKey: record.id) {
                        let data = await task.cancelByProducingResumeData()
                        let key = DownloadTaskKey(id: record.id, attempt: record.attempt)
                        if let receipt = await self.storage.stagedReceipt(key) {
                            await self.finished(key, receipt: receipt)
                        } else if let data {
                            _ = await self.change(record.id) { $0.resumeData = data }
                        }
                    }
                    self.httpActivity[record.id] = nil
                    self.httpWaiting.remove(record.id)
                }
                return workers
            }.value) ?? []
        // Workers may be waiting on the transaction queue themselves. Never join them inside it.
        for worker in workers { await worker.value }
        _ = try? await schedule {
            self.backgroundStopping = false
            self.endUsenetBackgroundTask()
            await self.drive()
        }.value
    }

    func enterBackground() {
        endUsenetBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Vesper download checkpoint") {
            [weak self] in
            // iOS calls this on the main thread and needs the time handed back before it returns.
            // Ending it later, from a task, can leave it open while Vesper is suspended and get the
            // app terminated.
            MainActor.assumeIsolated { self?.endUsenetBackgroundTask() }
        }
        submit {
            self.appBackground = true
            await self.drive()
        }
    }

    /// Checks every download against its files after `returning` from the background, or if that hasn't
    /// succeeded yet. Coming back from Control Center or an alert only carries on.
    func enterForeground(returning: Bool) {
        submit {
            self.appBackground = false
            if returning || !self.recovered { await self.recover() } else { await self.drive() }
        }
    }

    func updateUsenetIdleTimer() {
        let active = records.contains { $0.phase.isActive && DownloadPolicy.supportsUsenet($0.source) }
        if !records.contains(where: { $0.phase.isActive && preparations[$0.id] != nil })
            || background.isGranted
        {
            endUsenetBackgroundTask()
        }
        ScreenAwake.set(
            ScreenAwake.downloads,
            active: active && !appBackground && UsenetDownloadOptions.shared.keepAwake)
    }

    private func endUsenetBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
