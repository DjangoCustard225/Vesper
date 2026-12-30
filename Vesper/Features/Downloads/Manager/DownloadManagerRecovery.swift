import Foundation
import VesperCore

/// Picking up downloads from an earlier launch, and putting right any that stopped behind our back.
extension DownloadManager {
    func recover() async {
        do {
            if !writable {
                library = try await storage.load()
                writable = true
                error = nil
            }
            if recovered {
                library = try await storage.recover(library)
            } else {
                guard try await recoverFromEarlierLaunch() else { return }
            }
            disk = await storage.diskState()
            guard await settleStoppedDownloads() else { return }
            await linkSharedArtwork()
            resumeArtwork()
            startHTTPWatchdog()
            await drive()
        } catch {
            self.error =
                (error as? DownloadFailure)?.localizedDescription
                ?? "Downloads could not be restored. Your files have been preserved."
        }
    }

    /// Rejoins the transfers iOS carried on without the app. False when the result couldn't be saved.
    private func recoverFromEarlierLaunch() async throws -> Bool {
        try? FileManager.default.removeItem(
            at: DownloadFiles.root.appending(path: "UsenetTemporary", directoryHint: .isDirectory))
        let running = await session.allTasks
        library = try await storage.recover(library)
        disk = await storage.diskState()

        var proposed = library
        var rejoined = Set<UUID>()
        for task in running {
            guard let task = task as? URLSessionDownloadTask, let key = DownloadTaskKey(task.taskDescription),
                let index = proposed.records.firstIndex(where: {
                    $0.id == key.id && $0.attempt == key.attempt
                }),
                proposed.records[index].phase.isActive
            else {
                task.cancel()
                continue
            }
            rejoined.insert(key.id)
            rejoin(task, key: key, record: &proposed.records[index])
        }
        for index in proposed.records.indices {
            let record = proposed.records[index]
            proposed.records[index] = DownloadPolicy.recovered(
                record, hasTask: rejoined.contains(record.id), hasFile: fileURL(record) != nil)
        }
        guard await commit(proposed) else { return false }
        recovered = true
        await storage.reconcile(library)
        return true
    }

    private func rejoin(_ task: URLSessionDownloadTask, key: DownloadTaskKey, record: inout DownloadRecord) {
        tasks[key.id] = task
        guard record.phase != .pausing else {
            // The app was closed while pausing it, so the pause is finished now.
            Task {
                let data = await task.cancelByProducingResumeData()
                self.submit { await self.paused(key, data: data) }
            }
            return
        }
        record.phase = .downloading
        httpActivity[key.id] = (record.receivedBytes, ProcessInfo.processInfo.systemUptime)
        task.resume()
    }

    /// Corrects downloads that say they are running when nothing is, and finished ones whose file has
    /// gone. False when the result couldn't be saved.
    private func settleStoppedDownloads() async -> Bool {
        var proposed = library
        var hasChanges = false
        for index in proposed.records.indices {
            let record = proposed.records[index]
            let hasTask = tasks[record.id] != nil || preparations[record.id] != nil
            let hasFile = fileURL(record) != nil
            guard (record.phase.isActive && !hasTask) || (record.phase == .completed && !hasFile) else {
                continue
            }
            proposed.records[index] = DownloadPolicy.recovered(record, hasTask: hasTask, hasFile: hasFile)
            hasChanges = true
        }
        return hasChanges ? await commit(proposed) : true
    }
}
