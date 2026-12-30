import Foundation
import VesperCore

/// Downloads a file in parts, several at once, and joins them. Finished parts are kept, so a paused or
/// interrupted download goes on from them as long as the file on the server is still the same.
actor HTTPParallelDownload {
    /// What is saved beside the parts.
    private struct Journal: Codable {
        let identity: HTTPRangeIdentity
        var completed: Set<Int>
    }
    private let root: URL
    private let identity: HTTPRangeIdentity
    private let source: URL
    private let cellular: Bool
    private let report: @Sendable (Int64, Int64) async -> Void
    private let finishing: @Sendable (DownloadWorkProgress) async -> Void
    private var completed: Set<Int> = []
    private var inFlight: [Int: Int64] = [:]
    private var lastProgress: TimeInterval = 0
    private let ranges: [Range<Int64>]
    private var journalURL: URL { root.appending(path: "ranges.json") }
    private func part(_ index: Int) -> URL { root.appending(path: "\(index).part") }

    init(
        root: URL, source: URL, identity: HTTPRangeIdentity, cellular: Bool,
        report: @escaping @Sendable (Int64, Int64) async -> Void,
        finishing: @escaping @Sendable (DownloadWorkProgress) async -> Void = { _ in }
    ) {
        self.root = root
        self.source = source
        self.identity = identity
        self.report = report
        self.finishing = finishing
        self.cellular = cellular
        ranges = HTTPDownloadPolicy.ranges(total: identity.total)
    }

    func run(destination: URL) async throws -> DownloadReceipt {
        try restore()
        await emitProgress(force: true)
        try await fetchMissingParts()
        try Task.checkCancellation()
        guard completed.count == ranges.count else { throw DownloadFailure.incomplete }
        return try await assemble(into: destination)
    }

    // MARK: - Parts

    /// Takes over the parts an earlier run finished, unless the file has changed on the server since.
    private func restore() throws {
        let saved = try? JSONDecoder().decode(Journal.self, from: Data(contentsOf: journalURL))
        if let saved, saved.identity == identity {
            completed = saved.completed.filter { index in
                ranges.indices.contains(index) && DownloadFiles.size(part(index)) == ranges[index].count
            }
        } else {
            completed = []
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try DownloadFiles.protect(root)
    }

    /// Four at a time, starting another as each finishes.
    private func fetchMissingParts() async throws {
        var missing = ranges.indices.filter { !completed.contains($0) }.makeIterator()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                if let index = missing.next() { group.addTask { try await self.fetch(index) } }
            }
            while try await group.next() != nil {
                try Task.checkCancellation()
                if let index = missing.next() { group.addTask { try await self.fetch(index) } }
            }
        }
    }

    private func fetch(_ index: Int) async throws {
        let range = ranges[index]
        var request = URLRequest(url: source)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue(identity.etag, forHTTPHeaderField: "If-Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let transfer = HTTPRangeTransfer(identity: identity, range: range) { bytes in
            Task { await self.received(index, bytes: bytes) }
        }
        let session = URLSession(
            configuration: Self.configuration(cellular: cellular), delegate: transfer, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (temporary, answer) = try await transfer.download(session: session, request: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()

        // Checked again, as a small part can finish before the transfer looks at the answer.
        guard let response = answer as? HTTPURLResponse else { throw DownloadFailure.response }
        if let rejection = HTTPRangeTransfer.rejection(of: response, range: range, identity: identity) {
            throw rejection
        }
        let size = Int64(range.count)
        guard DownloadFiles.size(temporary) == size,
            response.expectedContentLength < 0 || response.expectedContentLength == size
        else { throw HTTPDownloadError.invalidRange }
        if index == 0 {
            try DownloadPolicy.validate(
                status: 206, mime: response.mimeType, prefix: DownloadFiles.prefix(temporary))
        }
        try keep(temporary, as: index)
        await emitProgress(force: true)
    }

    private static func configuration(cellular: Bool) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.allowsCellularAccess = cellular
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        return configuration
    }

    private func keep(_ temporary: URL, as index: Int) throws {
        try? FileManager.default.removeItem(at: part(index))
        try FileManager.default.moveItem(at: temporary, to: part(index))
        try DownloadFiles.protect(part(index))
        completed.insert(index)
        inFlight[index] = nil
        try JSONEncoder().encode(Journal(identity: identity, completed: completed)).write(
            to: journalURL, options: .atomic)
    }

    // MARK: - Joining the parts

    private func assemble(into destination: URL) async throws -> DownloadReceipt {
        let assembled = root.appending(path: "assembled.partial")
        try? FileManager.default.removeItem(at: assembled)
        guard FileManager.default.createFile(atPath: assembled.path, contents: nil) else {
            throw DownloadFailure.storage
        }
        let output = try FileHandle(forWritingTo: assembled)
        await finishing(DownloadWorkProgress(.assembling))
        do {
            try await joinParts(into: output)
            try output.synchronize()
            try output.close()
            try Task.checkCancellation()
            await finishing(DownloadWorkProgress(.assembling, fraction: 1))
            guard DownloadFiles.size(assembled) == identity.total else { throw DownloadFailure.incomplete }
            try DownloadPolicy.validate(status: 200, mime: nil, prefix: DownloadFiles.prefix(assembled))
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: assembled, to: destination)
            try DownloadFiles.protect(destination)
            return DownloadReceipt(location: destination, status: 200, mime: nil, total: identity.total)
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: assembled)
            throw error
        }
    }

    private func joinParts(into output: FileHandle) async throws {
        var written: Int64 = 0
        var lastReport = ProcessInfo.processInfo.systemUptime
        for index in ranges.indices {
            let input = try FileHandle(forReadingFrom: part(index))
            defer { try? input.close() }
            while true {
                try Task.checkCancellation()
                let bytes = try DownloadFileIO.copyChunk(from: input, to: output)
                guard bytes > 0 else { break }
                written += bytes
                let now = ProcessInfo.processInfo.systemUptime
                guard now - lastReport >= 1 else { continue }
                lastReport = now
                let fraction = Double(written) / Double(identity.total)
                await finishing(DownloadWorkProgress(.assembling, fraction: fraction))
            }
        }
    }

    // MARK: - Progress

    private func received(_ index: Int, bytes: Int64) async {
        guard !completed.contains(index) else { return }
        inFlight[index] = min(Int64(ranges[index].count), max(0, bytes))
        await emitProgress(force: false)
    }

    private func emitProgress(force: Bool) async {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastProgress >= 1 else { return }
        lastProgress = now
        let committed = completed.reduce(Int64(0)) { $0 + Int64(ranges[$1].count) }
        await report(min(identity.total, committed + inFlight.values.reduce(0, +)), identity.total)
    }
}
