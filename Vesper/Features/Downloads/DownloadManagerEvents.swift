import Foundation
import UsenetEngine
import UserNotifications
import VesperCore

/// What transfers report: progress, waiting, finishing and failing.
extension DownloadManager {
    func matching(_ key: DownloadTaskKey) -> DownloadRecord? {
        records.first { $0.id == key.id && $0.attempt == key.attempt }
    }

    func receiveProgress(
        _ key: DownloadTaskKey, written: Int64, expected: Int64, etag: String? = nil, modified: String? = nil
    ) {
        submit {
            guard let record = self.matching(key), record.phase == .downloading else { return }
            self.progress(for: record).update(written, total: expected > 0 ? expected : record.expectedBytes)
            self.httpWaiting.remove(key.id)
            if written > (self.httpActivity[key.id]?.bytes ?? -1) {
                self.httpActivity[key.id] = (written, ProcessInfo.processInfo.systemUptime)
            }
            let checkpointDue = Date().timeIntervalSince(self.lastCheckpoint[key.id] ?? .distantPast) >= 5
            if record.message != nil || checkpointDue || (expected > 0 && record.expectedBytes != expected)
                || (record.etag == nil && etag != nil)
                || (record.lastModified == nil && modified != nil)
            {
                _ = await self.change(key.id) {
                    $0.message = nil
                    if expected > 0 { $0.expectedBytes = expected }
                    if checkpointDue { $0.receivedBytes = written }
                    if written >= 1024 * 1024, written > record.receivedBytes { $0.httpAuthRetries = 0 }
                    if let etag { $0.etag = etag }
                    if let modified { $0.lastModified = modified }
                }
            }
            if checkpointDue { self.lastCheckpoint[key.id] = Date() }
            self.refreshBackground()
            if checkpointDue, await self.storage.availableBytes() < DownloadPolicy.storageReserve {
                await self.pause(key.id)
                _ = await self.change(key.id) { $0.message = DownloadFailure.storage.localizedDescription }
            }
        }
    }

    func receiveCompletion(_ key: DownloadTaskKey, receipt: DownloadReceipt) {
        submit { await self.finished(key, receipt: receipt) }
    }

    func finished(_ key: DownloadTaskKey, receipt: DownloadReceipt) async {
        do {
            library = try await storage.complete(library, key: key, receipt: receipt)
            if matching(key)?.phase == .completed {
                tasks[key.id] = nil
                preparations[key.id] = nil
                httpActivity[key.id] = nil
                httpWaiting.remove(key.id)
                try? FileManager.default.removeItem(at: DownloadFiles.httpDirectory(key.id))
                if let record = matching(key), DownloadPolicy.supportsUsenet(record.source) {
                    try? FileManager.default.removeItem(at: UsenetDownloadTransfer.directory(key.id))
                    try? SecureStorage.delete(.archivePassword(key.id))
                    notifyDownload(record)
                }
            }
            disk = await storage.diskState()
        } catch {
            tasks[key.id] = nil
            // A saved final file is preserved and completed by the next reconciliation.
            if let record = matching(key), await storage.file(record) != nil {
                self.error =
                    "The file is saved, but its record could not be updated. Free storage and reopen Downloads."
            } else if matching(key) != nil {
                _ = await change(key.id) {
                    $0.phase = .failed
                    $0.message =
                        (error as? DownloadFailure)?.localizedDescription
                        ?? "The downloaded file could not be saved. Free storage and retry."
                }
            }
        }
        await drive()
    }

    func receiveFailure(_ key: DownloadTaskKey, code: Int, resumeData: Data?) {
        submit { await self.failed(key, code: code, resumeData: resumeData) }
    }

    func failed(
        _ key: DownloadTaskKey, code: Int, resumeData: Data?, status: Int? = nil, retryAfter: String? = nil
    ) async {
        guard let record = matching(key), record.phase != .completed else { return }
        if record.phase == .pausing {
            if let resumeData { _ = await change(key.id) { $0.resumeData = resumeData } }
            return
        }
        guard record.phase == .downloading || record.phase == .preparing else { return }
        tasks[key.id] = nil
        httpActivity[key.id] = nil
        httpWaiting.remove(key.id)
        let http = !DownloadPolicy.supportsUsenet(record.source)
        let auth =
            http && [401, 403].contains(status ?? 0) && resolveSource != nil
            && (record.httpAuthRetries ?? 0) == 0 && record.retryCount < HTTPDownloadPolicy.maximumRetries
        let restart =
            http
            && HTTPDownloadPolicy.shouldRestartResume(
                code: code, status: status,
                wasResuming: record.httpWasResuming == true || record.resumeData != nil,
                recoveries: record.httpResumeRecoveries ?? 0)
        let delay = HTTPDownloadPolicy.retryDelay(
            status: status, code: code, retryAfter: retryAfter,
            attempt: record.retryCount + 1, jitter: Double.random(in: 0...1))
        _ = await change(key.id) {
            $0.receivedBytes = progress(for: record).bytes
            $0.resumeData =
                restart ? nil : (resumeData ?? (record.phase == .preparing ? record.resumeData : nil))
            $0.retryCount += 1
            let automatic = auth || restart || delay != nil
            $0.phase = automatic ? .queued : .failed
            $0.retryAt = automatic ? Date().addingTimeInterval(auth || restart ? 0 : (delay ?? 0)) : nil
            if auth {
                $0.httpAuthRetries = (record.httpAuthRetries ?? 0) + 1
                $0.httpRefreshSource = true
                $0.fetchedAt = .distantPast
                $0.message = "Refreshing expired download link…"
            } else if restart {
                $0.httpResumeRecoveries = (record.httpResumeRecoveries ?? 0) + 1
                $0.httpWasResuming = false
                $0.receivedBytes = 0
                $0.message = "Restarting because the server could not resume this file"
            } else if delay != nil {
                $0.message = "Waiting to retry"
            } else if status == 401 || status == 403 {
                $0.fetchedAt = .distantPast
                $0.message = "The download link expired. Retry or choose another source."
            } else if let status {
                $0.message = "The download server returned HTTP \(status). Retry or choose another source."
            } else {
                $0.message = "Download interrupted. Check your connection, storage and source, then retry."
            }
        }
        await drive()
    }

    func receiveHTTPFailure(
        _ key: DownloadTaskKey, status: Int?, code: Int, retryAfter: String?, resumeData: Data? = nil
    ) {
        submit {
            await self.failed(key, code: code, resumeData: resumeData, status: status, retryAfter: retryAfter)
        }
    }

    func receiveResumed(_ key: DownloadTaskKey, offset: Int64, total: Int64) {
        submit {
            guard let record = self.matching(key), record.phase == .downloading else { return }
            self.httpWaiting.remove(key.id)
            self.httpActivity[key.id] = (offset, ProcessInfo.processInfo.systemUptime)
            self.progress(for: record).reset(bytes: offset, total: total > 0 ? total : record.expectedBytes)
            _ = await self.change(key.id) {
                $0.receivedBytes = offset
                $0.httpWasResuming = offset > 0
                if total > 0 { $0.expectedBytes = total }
                if offset == 0, record.receivedBytes > 0 { $0.message = "The server restarted this download" }
            }
        }
    }

    func receiveWaiting(_ key: DownloadTaskKey) {
        submit {
            guard self.matching(key)?.phase == .downloading else { return }
            self.httpWaiting.insert(key.id)
            _ = await self.change(key.id) {
                $0.message =
                    self.cellularNetwork && !self.allowsCellular
                    ? "Waiting for Wi-Fi" : "Waiting for connection"
            }
        }
    }

    func receiveRejection(_ key: DownloadTaskKey, status: Int) {
        submit {
            guard self.matching(key)?.phase.isActive == true else { return }
            if status != 200 && status != 206 {
                await self.failed(key, code: 0, resumeData: nil, status: status)
                return
            }
            self.tasks[key.id] = nil
            _ = await self.change(key.id) {
                $0.phase = .failed
                if status == 401 || status == 403 { $0.fetchedAt = .distantPast }
                $0.message =
                    status == 200 || status == 206
                    ? DownloadFailure.unsupported.localizedDescription
                    : DownloadFailure.response.localizedDescription
            }
            await self.drive()
        }
    }

    func finishBackgroundEvents() {
        submit {
            let completion = self.backgroundCompletion
            self.backgroundCompletion = nil
            completion?()
        }
    }

    private func notifyDownload(_ record: DownloadRecord) {
        guard UsenetDownloadOptions.shared.notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = "Download complete"
        content.body = record.media.name
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: record.id.uuidString, content: content, trigger: nil))
    }
}
