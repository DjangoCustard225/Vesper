//
//  NZBDownloadEngine+Worker.swift
//  DownloadEngine
//
//  A worker owns one connection. It takes an article from the queue, tries it until it is settled,
//  and takes the next.
//
//      runWorker  one worker's whole life
//      settle     one article, tried up to `maxAttempts` times, not counting tries while offline
//      attempt    one try: connect if needed, fetch, decode, write
//
//  These functions are `nonisolated`, so workers fetch and decode side by side. They only step onto
//  the engine's actor to record results.
//

import Foundation
import UsenetWire

/// What all the workers of a job share.
struct WorkerPlan: Sendable {
    let server: ServerConfig
    let scheduler: SegmentScheduler
    let assembler: FileAssembler
    let rateLimiter: RateLimiter?
    let fallbacks: [FallbackServer]
    /// Whether a worker may quit when the server refuses its connection, leaving the rest to carry on.
    var allowsPoolReduction = true
}

/// How one try at an article went.
private enum Attempt {
    /// Fetched, or known to be gone for good. On to the next article.
    case settled
    case failed(Setback)
    /// The job is over or this connection isn't wanted, so the worker quits.
    case stopWorker
}

/// Why a try failed, which decides what happens once the tries run out.
private enum Setback {
    /// The server couldn't be reached. While that goes for the whole job, it waits instead of giving up.
    case lostConnection
    /// The server's or this device's fault. The article goes back in the queue.
    case transient
    /// The article itself is damaged, so it counts as missing and PAR2 may repair it.
    case damaged(reason: String)
}

private enum Connecting {
    case connected(any DownloadConnection)
    case failed(Attempt)
}

extension NZBDownloadEngine {
    private static let maxAttempts = 5

    // MARK: - The worker

    nonisolated func runWorker(
        _ plan: WorkerPlan, initialConnection: (any DownloadConnection)? = nil
    ) async {
        var connection = initialConnection
        while !Task.isCancelled, let item = await plan.scheduler.next() {
            guard await settle(item, plan, connection: &connection) else { break }
        }
        await drop(&connection)
    }

    /// Tries an article until it is settled or the tries run out. Returns false when the worker should
    /// quit; cancelling never records an outcome.
    private nonisolated func settle(
        _ item: SegmentScheduler.WorkItem, _ plan: WorkerPlan, connection: inout (any DownloadConnection)?
    ) async -> Bool {
        var failures = 0
        var countedFailures = 0
        var signsOfLife = await run.signsOfLife
        while !Task.isCancelled {
            let setback: Setback
            switch await attempt(item, plan, connection: &connection) {
            case .settled: return true
            case .stopWorker: return false
            case .failed(let reason): setback = reason
            }
            failures += 1
            var isOffline = false
            if case .lostConnection = setback { isOffline = await noteLostConnection(since: signsOfLife) }
            if !isOffline { countedFailures += 1 }
            signsOfLife = await run.signsOfLife

            if countedFailures < Self.maxAttempts {
                try? await Task.sleep(for: Self.backoff(afterAttempt: failures))
                continue
            }
            switch setback {
            case .lostConnection, .transient:
                if Task.isCancelled { return false }
                await handBack(item, scheduler: plan.scheduler)
            case .damaged(let reason):
                await markMissing(item, reason: reason)
            }
            return true
        }
        return false
    }

    private nonisolated func attempt(
        _ item: SegmentScheduler.WorkItem, _ plan: WorkerPlan, connection: inout (any DownloadConnection)?
    ) async -> Attempt {
        if connection == nil {
            switch await connect(for: item, plan) {
            case .connected(let opened): connection = opened
            case .failed(let result): return result
            }
        }
        do {
            let lines = try await fetch(item, plan, connection: &connection)
            let segment = try Self.decode(lines, for: item)
            try await save(segment, for: item, assembler: plan.assembler)
            return .settled
        } catch NNTPError.articleUnavailable {
            // Gone for good, but the connection is healthy, so it is kept.
            await markMissing(item, reason: "article unavailable")
            return .settled
        } catch NNTPError.authenticationFailed(let code) {
            await drop(&connection)
            await recordAuthFailure(code: code)
            return .stopWorker
        } catch is CorruptArticle {
            await drop(&connection)
            return .failed(.damaged(reason: "CRC mismatch"))
        } catch is YEncError {
            await drop(&connection)
            return .failed(.damaged(reason: "decode error"))
        } catch {
            // The network or this device's storage. The connection may be half open, so it isn't reused.
            await drop(&connection)
            return .failed(Self.setback(for: error))
        }
    }

    private static func setback(for error: Error) -> Setback {
        (error as? NNTPError)?.isLostConnection == true ? .lostConnection : .transient
    }

    // MARK: - Connections

    /// Opens the job's first connection, noting a refused sign-in.
    func signIn(_ plan: WorkerPlan) async -> (any DownloadConnection)? {
        let connection = makeConnection(plan.server, plan.rateLimiter)
        do {
            try await connection.open()
            connectionOpened()
            return connection
        } catch {
            switch error as? NNTPError {
            case .authenticationFailed(let code): recordAuthFailure(code: code)
            case .badGreeting(502): recordAuthFailure(code: 502)
            default: break
            }
            await connection.close()
            return nil
        }
    }

    private nonisolated func connect(for item: SegmentScheduler.WorkItem, _ plan: WorkerPlan) async
        -> Connecting
    {
        let connection = makeConnection(plan.server, plan.rateLimiter)
        do {
            try await connection.open()
            await connectionOpened()
            return .connected(connection)
        } catch {
            await connection.close()
            guard let error = error as? NNTPError else { return .failed(.failed(.transient)) }
            if plan.allowsPoolReduction, await isOverConnectionLimit(error) {
                await handBack(item, scheduler: plan.scheduler)
                return .failed(.stopWorker)
            }
            switch error {
            case .authenticationFailed(let code):
                await recordAuthFailure(code: code)
                return .failed(.stopWorker)
            case .cancelled:
                return .failed(.stopWorker)
            default:
                return .failed(.failed(Self.setback(for: error)))
            }
        }
    }

    private nonisolated func drop(_ connection: inout (any DownloadConnection)?) async {
        guard let open = connection else { return }
        connection = nil
        await open.close()
        await connectionClosed()
    }

    // MARK: - Fetching one article

    /// The article's lines from the main server, or from the first fallback that has it.
    private nonisolated func fetch(
        _ item: SegmentScheduler.WorkItem, _ plan: WorkerPlan, connection: inout (any DownloadConnection)?
    ) async throws -> [Data] {
        guard let open = connection else { throw NNTPError.cancelled }
        do {
            return try await open.fetchBodyUnlessStalled(messageID: item.segment.messageID)
        } catch NNTPError.articleUnavailable(let code) {
            guard !plan.fallbacks.isEmpty else { throw NNTPError.articleUnavailable(code: code) }
            // Fallbacks can take a while, and the main server may count idle connections.
            await drop(&connection)
            for fallback in plan.fallbacks {
                try Task.checkCancellation()
                if let lines = try? await fallback.article(item.segment.messageID) { return lines }
            }
            try Task.checkCancellation()
            throw NNTPError.articleUnavailable(code: code)
        }
    }

    /// The article's bytes, once they are known to be the part that was asked for.
    private static func decode(_ lines: [Data], for item: SegmentScheduler.WorkItem) throws
        -> YEncDecodedSegment
    {
        let segment = try YEncDecoder.decode(bodyLines: lines)
        guard let fileSize = segment.header.size, fileSize > 0,
            segment.fileOffset <= fileSize, segment.data.count <= fileSize - segment.fileOffset,
            segment.declaredPartSize == segment.data.count,
            segment.header.part == nil || segment.header.part == item.segment.number,
            item.totalSegments == 1 || segment.header.isMultipart
        else { throw YEncError.emptyBody }
        if segment.crcMatches == false { throw CorruptArticle() }
        return segment
    }

    private nonisolated func save(
        _ segment: YEncDecodedSegment, for item: SegmentScheduler.WorkItem, assembler: FileAssembler
    ) async throws {
        try await rememberHeader(
            fileID: item.fileID, size: segment.header.size, name: segment.header.name)
        try await assembler.write(
            fileID: item.fileID, data: segment.data, at: segment.fileOffset,
            declaredFileSize: segment.header.size, declaredName: segment.header.name)
        await markCompleted(item, bytes: segment.data.count)
    }

    /// Waits longer after each failure, up to about 8 seconds, with some randomness so that workers
    /// don't all come back at once.
    private static func backoff(afterAttempt attempt: Int) -> Duration {
        let base = min(8.0, 0.25 * pow(2.0, Double(attempt - 1)))
        let jitter = Double.random(in: 0...0.4)
        return .milliseconds(Int((base + jitter) * 1000))
    }
}

/// An article whose bytes don't match their checksum.
private struct CorruptArticle: Error {}
