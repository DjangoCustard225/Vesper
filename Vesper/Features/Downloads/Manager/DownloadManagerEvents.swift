import Foundation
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
                await self.change(key.id) {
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
                await self.change(key.id) { $0.message = DownloadFailure.storage.localizedDescription }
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
                }
                if let record = matching(key) { notifyDownload(record) }
            }
            disk = await storage.diskState()
        } catch {
            tasks[key.id] = nil
            // A saved final file is preserved and completed by the next reconciliation.
            if let record = matching(key), await storage.file(record) != nil {
                self.error =
                    "The file is saved, but its record could not be updated. Free storage and reopen Downloads."
            } else if matching(key) != nil {
                await change(key.id) {
                    $0.phase = .failed
                    $0.message =
                        (error as? DownloadFailure)?.localizedDescription
                        ?? "The downloaded file could not be saved. Free some space and try again."
                }
            }
        }
        await drive()
    }

    func receiveFailure(_ key: DownloadTaskKey, code: Int, resumeData: Data?) {
        submit { await self.failed(key, code: code, resumeData: resumeData) }
    }

    /// A transfer stopped with an error. Queues it again when trying once more could help, and otherwise
    /// marks it as failed.
    func failed(
        _ key: DownloadTaskKey, code: Int, resumeData: Data?, status: Int? = nil, retryAfter: String? = nil
    ) async {
        guard let record = matching(key), record.phase != .completed else { return }
        if record.phase == .pausing {
            if let resumeData { await change(key.id) { $0.resumeData = resumeData } }
            return
        }
        guard record.phase == .downloading || record.phase == .preparing else { return }
        tasks[key.id] = nil
        httpActivity[key.id] = nil
        httpWaiting.remove(key.id)
        let isHTTP = !DownloadPolicy.supportsUsenet(record.source)
        let canRefreshLink =
            isHTTP && [401, 403].contains(status ?? 0) && resolveSource != nil
            && (record.httpAuthRetries ?? 0) == 0 && record.retryCount < HTTPDownloadPolicy.maximumRetries
        let cannotResume =
            isHTTP
            && HTTPDownloadPolicy.shouldRestartResume(
                code: code, status: status,
                wasResuming: record.httpWasResuming == true || record.resumeData != nil,
                recoveries: record.httpResumeRecoveries ?? 0)
        let delay = HTTPDownloadPolicy.retryDelay(
            status: status, code: code, retryAfter: retryAfter,
            attempt: record.retryCount + 1, jitter: Double.random(in: 0...1))

        await change(key.id) {
            $0.receivedBytes = progress(for: record).bytes
            $0.resumeData =
                cannotResume
                ? nil : (resumeData ?? (record.phase == .preparing ? record.resumeData : nil))
            $0.retryCount += 1
            if canRefreshLink {
                $0.retry(after: 0, message: "Refreshing expired download link…")
                $0.httpAuthRetries = (record.httpAuthRetries ?? 0) + 1
                $0.httpRefreshSource = true
                $0.fetchedAt = .distantPast
            } else if cannotResume {
                $0.retry(after: 0, message: "Restarting because the server could not resume this file")
                $0.httpResumeRecoveries = (record.httpResumeRecoveries ?? 0) + 1
                $0.httpWasResuming = false
                $0.receivedBytes = 0
            } else if let delay {
                $0.retry(after: delay, message: "Waiting to try again")
            } else {
                $0.phase = .failed
                $0.retryAt = nil
                if status == 401 || status == 403 { $0.fetchedAt = .distantPast }
                $0.message = Self.failureMessage(status: status)
            }
        }
        await drive()
    }

    private static func failureMessage(status: Int?) -> String {
        switch status {
        case 401, 403: "The download link expired. Try again or choose another source."
        case let status?: "The download server returned HTTP \(status). Try again or choose another source."
        case nil: "Download interrupted. Check your connection, storage and source, then try again."
        }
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
            await self.change(key.id) {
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
            await self.change(key.id) {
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
            await self.change(key.id) {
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
        guard DownloadOptions.shared.notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = "Download Finished"
        content.body = [record.media.name, record.episode?.label].compactMap { $0 }.joined(separator: " · ")
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: record.id.uuidString, content: content, trigger: nil))
    }
}

extension DownloadRecord {
    /// Vesper downloads it itself, in parts, where iOS would carry on with a whole file alone.
    var runsInApp: Bool { httpParallel == true || DownloadPolicy.supportsUsenet(source) }

    /// Puts the download back in the queue, to start by itself once `delay` has passed.
    fileprivate mutating func retry(after delay: TimeInterval, message: String) {
        phase = .queued
        retryAt = Date().addingTimeInterval(delay)
        self.message = message
    }
}
