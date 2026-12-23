import Network
import Observation
import UIKit
import UsenetEngine
import VesperCore

/// Every download and what it's doing. This file keeps the list and decides what runs next; the
/// DownloadManager files beside it do the work, and only they change what is kept here.
@MainActor @Observable final class DownloadManager {
    static let shared = DownloadManager()
    static let sessionID = "app.vesper.downloads"
    var library = DownloadLibrary() {
        didSet {
            // Library writes are frequent (byte counts while downloading); publish the completed
            // identities only when they change, so posters and badges don't redraw on each write.
            let aliases = Set(
                library.records.lazy.filter { $0.phase == .completed }.flatMap {
                    MediaIdentity.aliases($0.media)
                })
            if aliases != completedAliases { completedAliases = aliases }
            // Launch recovery settles downloads from an earlier run; only report ones that end now.
            if recovered, let outcome = Self.outcome(from: oldValue.records, to: library.records) {
                Haptics.play(outcome)
            }
        }
    }

    /// A haptic for a running download that just finished or failed while Vesper is open.
    private static func outcome(from old: [DownloadRecord], to new: [DownloadRecord]) -> Haptics.Kind? {
        guard UIApplication.shared.applicationState == .active else { return nil }
        let running = Set(old.lazy.filter { $0.phase == .preparing || $0.phase == .downloading }.map(\.id))
        guard !running.isEmpty else { return nil }
        var outcome: Haptics.Kind?
        for record in new where running.contains(record.id) {
            if record.phase == .failed { return .error }
            if record.phase == .completed { outcome = .success }
        }
        return outcome
    }
    /// Identity aliases of every completed download, for constant-time "is it downloaded" checks.
    private(set) var completedAliases: Set<String> = []
    var disk = DownloadDiskState()
    var error: String?
    private(set) var networkAvailable = false
    private(set) var networkStatusKnown = false
    private(set) var cellularNetwork = false
    var fileLeases = DownloadFileLeases()
    var protectedIDs: Set<UUID> { fileLeases.ids }
    @ObservationIgnored var resolveSource: (@MainActor (DownloadRecord) async throws -> StreamSource)?
    @ObservationIgnored var backgroundCompletion: (() -> Void)?
    @ObservationIgnored let storage = DownloadStorage(root: DownloadFiles.root)
    @ObservationIgnored var writable = false
    @ObservationIgnored var recovered = false
    @ObservationIgnored private var operationTail: Task<Void, Never>?
    @ObservationIgnored var tasks: [UUID: URLSessionDownloadTask] = [:]
    @ObservationIgnored var preparations: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var artworkTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var detailArtworkSnapshots: [String: DetailArtwork] = [:]
    @ObservationIgnored var progressValues: [UUID: DownloadProgress] = [:]
    @ObservationIgnored var lastCheckpoint: [UUID: Date] = [:]
    @ObservationIgnored var appBackground = UIApplication.shared.applicationState == .background
    @ObservationIgnored var backgroundStopping = false
    @ObservationIgnored var usenetPlaybackReservation: UUID?
    @ObservationIgnored var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored var httpWatchdog: Task<Void, Never>?
    @ObservationIgnored var httpActivity: [UUID: (bytes: Int64, time: TimeInterval)] = [:]
    @ObservationIgnored var httpWaiting = Set<UUID>()
    @ObservationIgnored var retryWake: Task<Void, Never>?
    @ObservationIgnored var policyPauses: Set<UUID> = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let delegate = DownloadSessionDelegate()
    @ObservationIgnored lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 7 * 24 * 60 * 60
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
    }()
    @ObservationIgnored lazy var background: DownloadBackgroundCoordinator = {
        let coordinator = DownloadBackgroundCoordinator(scheduler: NativeDownloadBackgroundScheduler())
        coordinator.onPermissionChange = { [weak self] in
            self?.submit { await self?.drive() }
        }
        coordinator.onStop = { [weak self] in await self?.stopBackgroundDownloads() }
        return coordinator
    }()
    var backgroundStatus: String? { background.status }

    private init() {
        monitor.pathUpdateHandler = { path in
            let available = path.status == .satisfied, cellular = path.usesInterfaceType(.cellular)
            DispatchQueue.main.async {
                let manager = DownloadManager.shared
                // Launch shows a spinner until the first status is known, and download recovery can be
                // ahead of it in the queue. Publish that first status at once; downloads still act on
                // it in order below.
                if !manager.networkStatusKnown {
                    manager.networkAvailable = available
                    manager.cellularNetwork = cellular
                    manager.networkStatusKnown = true
                }
                manager.submit {
                    manager.networkAvailable = available
                    manager.cellularNetwork = cellular
                    manager.networkStatusKnown = true
                    manager.resumeArtwork()
                    await manager.drive()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.vesper.download-network"))
    }

    /// A command holds its turn across storage awaits. Network preparation runs outside this queue.
    func schedule<T: Sendable>(_ operation: @escaping @MainActor () async throws -> T) -> Task<
        T, Error
    > {
        let previous = operationTail
        let task = Task { @MainActor in
            await previous?.value
            return try await operation()
        }
        operationTail = Task { _ = try? await task.value }
        return task
    }

    func submit(_ operation: @escaping @MainActor () async -> Void) { _ = schedule(operation) }
    var records: [DownloadRecord] { library.records }
    var allowsCellular: Bool { library.allowsCellular }
    var canTransfer: Bool { networkAvailable && (!cellularNetwork || allowsCellular) }
    var completed: [DownloadRecord] { records.filter { $0.phase == .completed } }
    /// Whether a completed download is the same title as `item`. Unlike scanning `completed`,
    /// this only invalidates a view when the set of completed titles changes.
    func hasCompletedTitle(_ item: MediaItem) -> Bool {
        !completedAliases.isDisjoint(with: MediaIdentity.aliases(item))
    }
    var usedBytes: Int64 { disk.savedBytes }
    var partialBytes: Int64 {
        max(
            disk.incomingBytes,
            records.filter { $0.phase != .completed }.reduce(0) {
                $0 + (progressValues[$1.id]?.bytes ?? $1.receivedBytes)
            })
    }

    func progress(for record: DownloadRecord) -> DownloadProgress {
        if let value = progressValues[record.id] { return value }
        let value = DownloadProgress()
        value.reset(bytes: record.receivedBytes, total: record.expectedBytes)
        progressValues[record.id] = value
        return value
    }

    func start() { submit { await self.recover() } }
    func ready() async {
        _ = try? await schedule { if !self.recovered { await self.recover() } }.value
    }

    func recover() async {
        do {
            if !writable {
                library = try await storage.load()
                writable = true
                error = nil
            }
            if !recovered {
                try? FileManager.default.removeItem(
                    at: DownloadFiles.root.appending(path: "UsenetTemporary", directoryHint: .isDirectory))
                let existing = await session.allTasks
                library = try await storage.recover(library)
                disk = await storage.diskState()
                var proposed = library, retained = Set<UUID>()
                for task in existing {
                    guard let task = task as? URLSessionDownloadTask,
                        let key = DownloadTaskKey(task.taskDescription),
                        let index = proposed.records.firstIndex(where: {
                            $0.id == key.id && $0.attempt == key.attempt
                        }),
                        proposed.records[index].phase.isActive
                    else {
                        task.cancel()
                        continue
                    }
                    retained.insert(key.id)
                    tasks[key.id] = task
                    if proposed.records[index].phase == .pausing {
                        Task {
                            let data = await task.cancelByProducingResumeData()
                            self.submit { await self.paused(key, data: data) }
                        }
                    } else {
                        proposed.records[index].phase = .downloading
                        httpActivity[key.id] = (
                            proposed.records[index].receivedBytes, ProcessInfo.processInfo.systemUptime
                        )
                        task.resume()
                    }
                }
                for index in proposed.records.indices {
                    let record = proposed.records[index]
                    proposed.records[index] = DownloadPolicy.recovered(
                        record, hasTask: retained.contains(record.id), hasFile: fileURL(record) != nil)
                }
                guard await commit(proposed) else { return }
                recovered = true
                await storage.reconcile(library)
            } else {
                library = try await storage.recover(library)
            }
            disk = await storage.diskState()
            var proposed = library
            var changed = false
            for index in proposed.records.indices {
                let record = proposed.records[index]
                let hasTask = tasks[record.id] != nil || preparations[record.id] != nil
                if (record.phase.isActive && !hasTask)
                    || (record.phase == .completed && fileURL(record) == nil)
                {
                    proposed.records[index] = DownloadPolicy.recovered(
                        record, hasTask: hasTask, hasFile: fileURL(record) != nil)
                    changed = true
                }
            }
            if changed, !(await commit(proposed)) { return }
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

    @discardableResult func commit(_ proposed: DownloadLibrary) async -> Bool {
        guard writable else { return false }
        do {
            try await storage.save(proposed)
            library = proposed
            refreshBackground(force: true)
            return true
        } catch {
            self.error = "Changes to downloads could not be saved. Your existing files have been preserved."
            return false
        }
    }

    @discardableResult func change(_ id: UUID, _ edit: (inout DownloadRecord) -> Void) async -> Bool {
        var proposed = library
        guard let index = proposed.records.firstIndex(where: { $0.id == id }) else { return false }
        edit(&proposed.records[index])
        return await commit(proposed)
    }

    func drive() async {
        refreshBackground(force: true)
        guard recovered, writable, !backgroundStopping else { return }
        for record in records where record.phase.isActive && record.phase != .pausing {
            let usenet = DownloadPolicy.supportsUsenet(record.source)
            let inProcess = usenet || record.httpParallel == true || preparations[record.id] != nil
            if (inProcess && (!canTransfer || !canExecuteInProcess))
                || (usenet && usenetPlaybackReservation != nil)
            {
                policyPauses.insert(record.id)
                await pause(record.id)
            }
        }
        updateUsenetIdleTimer()
        guard canTransfer else { return }
        retryWake?.cancel()
        retryWake = nil
        let now = Date()
        let usenetActive = records.contains { $0.phase.isActive && DownloadPolicy.supportsUsenet($0.source) }
        var reservedUsenet = usenetActive
        let eligible = records.filter { record in
            guard record.phase == .queued else { return true }
            guard (record.retryAt ?? .distantPast) <= now else { return false }
            guard canExecuteInProcess else { return false }
            guard DownloadPolicy.supportsUsenet(record.source) else { return true }
            guard usenetPlaybackReservation == nil, !reservedUsenet else { return false }
            reservedUsenet = true
            return true
        }
        for record in DownloadPolicy.next(eligible, now: now) { await prepare(record) }
        if let next = records.filter({ $0.phase == .queued }).compactMap(\.retryAt).filter({ $0 > now })
            .min()
        {
            retryWake = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow))) } catch { return }
                self?.submit { await self?.drive() }
            }
        }
    }
    @ObservationIgnored var removing = Set<UUID>()
}
