import Foundation
import VesperCore

/// Carrying a Usenet download through, and keeping its record up to date.
extension DownloadManager {
    func transferUsenet(_ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource) async throws {
        let callbacks = UsenetDownloadCallbacks(
            begin: { total in
                try Task.checkCancellation()
                try await self.schedule {
                    try await self.beginUsenet(record, key: key, source: source, total: total)
                }.value
            },
            progress: { written, total in
                self.receiveProgress(key, written: written, expected: total)
            },
            waiting: { self.receiveWaiting(key) },
            stage: { work in
                try await self.schedule {
                    try self.requireDownloading(key)
                    self.progress(for: record).work = work
                    try await self.requireChange(key.id) {
                        $0.message = work.stage.title
                        $0.usenetFinishing = true
                    }
                }.value
            },
            finishing: { work in
                guard self.matching(key)?.phase == .downloading else { return }
                self.progress(for: record).work = work
                self.refreshBackground()
            })
        let transfer = UsenetDownloadTransfer(record: record, source: source, callbacks: callbacks)
        let result = try await transfer.run(key: key)
        try Task.checkCancellation()
        try await schedule {
            try self.requireDownloading(key)
            let type = (result.filename as NSString).pathExtension.lowercased()
            try await self.requireChange(key.id) {
                $0.fileName = key.id.uuidString + "." + type
                $0.expectedBytes = result.receipt.total
                $0.usenetNeedsPassword = nil
                $0.usenetFiles = nil
                $0.usenetFinishing = nil
            }
            await self.finished(key, receipt: result.receipt)
        }.value
    }

    private func beginUsenet(
        _ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource, total: Int64
    ) async throws {
        try requireReady(key)
        let left = DownloadPolicy.usenetBytesRemaining(total: total, received: record.receivedBytes)
        try await requireSpace(for: key, adding: [left], usenet: true)
        try await requireChange(key.id) {
            $0.phase = .downloading
            $0.source = source
            $0.fetchedAt = Date()
            $0.fileName = key.id.uuidString + ".mkv"
            $0.expectedBytes = total
            $0.resumeData = nil
            $0.message = nil
            $0.usenetFinishing = false
        }
        progress(for: record).reset(bytes: record.receivedBytes, total: total)
    }
}
