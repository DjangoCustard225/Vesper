//
//  NZBDownloadEngine.swift
//  DownloadEngine
//
//  Runs one download job from start to finish. Start reading at `execute`, which lists the steps.
//
//  - NZBDownloadEngine.swift           The public API and the steps of a job.
//  - NZBDownloadEngine+Resume.swift    What an earlier run left behind, and saving it for the next one.
//  - NZBDownloadEngine+Worker.swift    Fetching articles: many workers, each with its own connection.
//  - NZBDownloadEngine+Progress.swift  Counting what was fetched, and finishing files.
//
//  Pausing is a cancel, and resuming is a new run: it loads the checkpoint and skips what is done.
//
//  The one rule to keep: an article is recorded as `missing` ONLY when the server says it is gone
//  (430/423/420) or its bytes are corrupt every time. Timeouts and dropped connections are tried
//  again, and if they never clear up the job fails as retryable. While nothing gets through at all,
//  the device is offline and the job waits. A bad connection slows a download down; it never leaves a
//  hole in the file.
//

import Foundation
import UsenetWire

public actor NZBDownloadEngine {
    let makeConnection: @Sendable (ServerConfig, RateLimiter?) -> any DownloadConnection
    var currentTask: Task<Void, Never>?
    /// Everything known about the job being run. One job runs at a time.
    var run = JobRun()

    public init() {
        makeConnection = { NNTPConnection(config: $0, rateLimiter: $1) }
    }

    init(makeConnection: @escaping @Sendable (ServerConfig, RateLimiter?) -> any DownloadConnection) {
        self.makeConnection = makeConnection
    }

    // MARK: - Public API

    /// Starts or resumes a job. The stream yields progress and ends with `.finished`.
    /// Cancelling the task that reads the stream, or calling `cancel()`, stops the job.
    public func run(
        job: JobSpec, server: ServerConfig, fallbackServers: [ServerConfig] = []
    ) -> AsyncStream<EngineEvent> {
        let (stream, continuation) = AsyncStream<EngineEvent>.makeStream()
        let task = Task { [weak self] in
            await self?.execute(job: job, server: server, fallbackServers: fallbackServers) {
                continuation.yield($0)
            }
            continuation.finish()
        }
        currentTask = task
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func cancel() {
        currentTask?.cancel()
    }

    public func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
    }

    // MARK: - The steps of a job

    private func execute(
        job: JobSpec, server: ServerConfig, fallbackServers: [ServerConfig],
        emit: @escaping @Sendable (EngineEvent) -> Void
    ) async {
        let assembler = FileAssembler(directory: job.workingDirectory)
        let checkpoints = CheckpointStore(directory: job.workingDirectory, jobID: job.id)
        run = JobRun(jobID: job.id, emit: emit, assembler: assembler, checkpoints: checkpoints)

        do {
            restore(from: await checkpoints.load(), job: job)
            try reopenFilesWithHoles(in: job)
            try await prepareFiles(of: job, assembler: assembler)
        } catch {
            let reason = (error as? JobFailure)?.reason ?? error.localizedDescription
            emit(.finished(.failed(reason: reason)))
            return
        }

        let ticker = reportProgressEverySecond()
        await fetchArticles(of: job, server: server, fallbackServers: fallbackServers, assembler: assembler)
        ticker.cancel()

        await finalizeResolvedFiles(of: job)
        await assembler.closeAll()
        await checkpoints.flush(run.checkpoint)
        emit(.finished(outcome))
    }

    private func fetchArticles(
        of job: JobSpec, server: ServerConfig, fallbackServers: [ServerConfig], assembler: FileAssembler
    ) async {
        let rateLimiter = RateLimiter(bytesPerSecond: server.bytesPerSecondLimit)
        let scheduler = SegmentScheduler(files: job.files, resolved: run.completed)
        var plan = WorkerPlan(
            server: server, scheduler: scheduler, assembler: assembler, rateLimiter: rateLimiter,
            fallbacks: fallbackServers.map { FallbackServer($0, rateLimiter: rateLimiter) })
        let remaining = await scheduler.remainingCount
        let workerCount = max(1, min(server.maxConnections, remaining == 0 ? 1 : remaining))

        // One connection signs in before the others open. If the server then turns an extra one
        // away, that is its connection limit and not a wrong password.
        let firstConnection = remaining > 0 ? await signIn(plan) : nil
        await withTaskGroup(of: Void.self) { [plan] group in
            for index in 0..<workerCount {
                group.addTask { [weak self] in
                    await self?.runWorker(plan, initialConnection: index == 0 ? firstConnection : nil)
                }
            }
        }

        // A worker turned away late can hand its article back after the others have finished.
        if !Task.isCancelled, run.authFailureReason == nil, await scheduler.remainingCount > 0 {
            plan.allowsPoolReduction = false
            await runWorker(plan)
        }
    }

    /// How the job ended, most important reason first. Only a job with nothing left to fetch counts
    /// as completed; a wrong password or a lost connection can be retried.
    private var outcome: EngineResult {
        if let reason = run.storageFailureReason ?? run.authFailureReason {
            return .failed(reason: reason)
        }
        if Task.isCancelled { return .cancelled }
        if !run.transientlyFailed.isEmpty {
            return .failed(
                reason:
                    "The connection dropped before the download finished. Retry to pick up where it left off."
            )
        }
        return .completed(downloadedBytes: run.downloadedBytes, missingSegments: run.missing.count)
    }
}

/// Why a job can't start, in words for the user.
struct JobFailure: Error {
    let reason: String
}

/// What is known about the job being run. Segment and file IDs are those in its `JobSpec`.
struct JobRun {
    var jobID = ""
    var emit: (@Sendable (EngineEvent) -> Void)?
    var assembler: FileAssembler?
    var checkpoints: CheckpointStore?
    var lastCheckpoint: ContinuousClock.Instant?

    // Segments, by how they ended.
    var completed: Set<String> = []
    var missing: Set<String> = []
    /// Given up on because of the connection. Never saved, so the next run tries them again.
    var transientlyFailed: Set<String> = []

    // Files, by file ID.
    var segmentCounts: [String: Int] = [:]
    var resolvedCounts: [String: Int] = [:]
    var missingCounts: [String: Int] = [:]
    var finalizedFiles: Set<String> = []
    var finalizedNames: [String: String] = [:]
    var decodedSizes: [String: Int] = [:]

    // Speed.
    var downloadedBytes = 0
    var bytesAtLastTick = 0
    var smoothedBytesPerSecond = 0.0

    // The server.
    var activeConnections = 0
    var hasSignedIn = false
    /// Goes up whenever the server is reached or an article is settled.
    var signsOfLife = 0
    var lastSignOfLife = ContinuousClock.now
    /// Nothing gets through at the moment.
    var isOffline = false
    var reportedWaiting = false

    // What stopped the job.
    var authFailureReason: String?
    var storageFailureReason: String?

    var checkpoint: Checkpoint {
        Checkpoint(
            jobID: jobID, completedSegmentIDs: completed, missingSegmentIDs: missing,
            finalizedFilenames: finalizedNames, decodedSizes: decodedSizes)
    }
}
