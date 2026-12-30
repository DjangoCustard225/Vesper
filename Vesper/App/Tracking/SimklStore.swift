import Foundation
import Observation
import VesperCore

/// The user's SIMKL account: signing in, sending what is watched here, and bringing in what was watched
/// elsewhere.
///
/// `revision` changes on every sign-out and change of service. Work that was started before then compares
/// it and stops, so one account's history never ends up in another's.
@MainActor @Observable
final class SimklStore {
    private(set) var isConnected = false
    private(set) var isAuthorizing = false
    /// SIMKL rejected the saved sign-in; the user needs to sign in again.
    private(set) var needsReconnect = false
    private(set) var deviceCode: SimklDeviceCode?
    var error: String?
    private(set) var scrobbleError: String?
    var scrobbling: Bool {
        didSet {
            UserDefaults.standard.set(scrobbling, forKey: "simklScrobbling")
            if !scrobbling {
                scrobbleDelivery.cancel()
                scrobbleError = nil
            }
        }
    }

    var syncWatched: Bool {
        didSet { UserDefaults.standard.set(syncWatched, forKey: "simklSyncWatched") }
    }
    @ObservationIgnored private let client: SimklClient
    @ObservationIgnored private let storage: SimklSyncStorage
    @ObservationIgnored private var stateWork: Task<Void, Error>?
    private(set) var stateLoaded = false
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private let scrobbleDelivery = TraktScrobbleDelivery()

    private(set) var state = SimklSyncState()
    private(set) var isSyncing = false
    @ObservationIgnored private var writable = true
    @ObservationIgnored private var checkedAccount = false
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    /// Something was marked here while a sync was running, which may be past the point of sending it.
    @ObservationIgnored private var changedDuringSync = false
    @ObservationIgnored private var authorizationTask: Task<Void, Never>?
    @ObservationIgnored private var authorizationID: UUID?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var nextSync = Date.distantPast
    /// Before trying a failed sync again, twice as long each time up to five minutes.
    @ObservationIgnored private var retryDelay = SimklStore.firstRetryDelay
    private static let firstRetryDelay: TimeInterval = 60
    /// Keychain couldn't be read at launch, as before the first unlock; it's read again later.
    @ObservationIgnored private var tokensUnreadable = false
    @ObservationIgnored private var lastVerified = Date.distantPast

    init(keychain: SecureStorage.Snapshot) {
        scrobbling = UserDefaults.standard.object(forKey: "simklScrobbling") as? Bool ?? true
        syncWatched = UserDefaults.standard.object(forKey: "simklSyncWatched") as? Bool ?? true
        var tokens: SimklTokens?
        do { tokens = try keychain.load(.simklTokens) } catch { tokensUnreadable = true }
        isConnected = tokens != nil
        let url = LibraryStorage.url.deletingLastPathComponent().appending(path: "simkl-sync.json")
        storage = SimklSyncStorage(repository: SimklSyncRepository(url: url))
        client = SimklClient(tokens: tokens) { value in
            if let value {
                try SecureStorage.save(value, for: .simklTokens)
            } else {
                try SecureStorage.delete(.simklTokens)
            }
        }
    }

    var connectionRevision: UUID { revision }
    var enabled: Bool { TrackingService.current == .simkl }

    // MARK: - Coming and going

    func suspendSync() {
        // A sync that was cut short, or a retry still to come, is made on return instead.
        if retryTask != nil || syncTask != nil { nextSync = .distantPast }
        retryDelay = Self.firstRetryDelay
        retryTask?.cancel()
        retryTask = nil
        syncTask?.cancel()
    }

    /// Reads the sign-in again if Keychain was locked when Vesper started.
    private func reloadTokensIfNeeded() async {
        guard tokensUnreadable else { return }
        let tokens: SimklTokens?
        do { tokens = try SecureStorage.load(.simklTokens) } catch { return }
        tokensUnreadable = false
        if !writable {
            // The saved sync information couldn't be read either; the next use reads it again.
            writable = true
            error = nil
        }
        guard let tokens, !isConnected else { return }
        await client.adopt(tokens)
        isConnected = true
    }

    /// Asks SIMKL whether the saved sign-in still works, so Settings never shows a dead one as
    /// connected. Being offline or a SIMKL outage leaves the status as it is. Runs at most every
    /// ten minutes unless `force`d, as when the SIMKL page opens.
    func verify(force: Bool = false) async {
        await reloadTokensIfNeeded()
        guard isConnected, !isAuthorizing, force || Date().timeIntervalSince(lastVerified) > 600 else {
            return
        }
        let current = revision
        do {
            let account = try await client.account()
            guard revision == current else { return }
            lastVerified = Date()
            keepName(of: account)
            if needsReconnect {
                needsReconnect = false
                error = nil
            }
        } catch SimklError.reconnect {
            guard revision == current else { return }
            lastVerified = Date()
            markNeedsReconnect()
        } catch {}
    }

    /// Remembers the account's name for Settings. The account itself is settled by the next sync.
    private func keepName(of account: SimklAccount) {
        guard account.name != state.accountName || !stateLoaded else { return }
        _ = updateState { $0.accountName = account.name }
    }

    private func markNeedsReconnect() {
        needsReconnect = true
        error = SimklError.reconnect.localizedDescription
        retryTask?.cancel()
        retryTask = nil
    }

    func pause() {
        revision = UUID()
        retryTask?.cancel()
        syncTask?.cancel()
        scrobbleDelivery.cancel()
        scrobbleError = nil
    }

    // MARK: - Saved state

    /// Settings can read saved sync information without activating the service or contacting SIMKL.
    func loadState() async {
        let current = revision
        do { try await updateState().value } catch is CancellationError {} catch {
            guard revision == current else { return }
            self.error = error.localizedDescription
        }
    }

    /// Each mutation starts from the last durable state and holds its turn across disk awaits.
    private func updateState(
        _ change: (@MainActor (inout SimklSyncState) throws -> Void)? = nil
    ) -> Task<Void, Error> {
        let previous = stateWork, current = revision
        let task = Task { @MainActor in
            _ = try? await previous?.value
            guard self.revision == current else { throw CancellationError() }
            guard self.writable else { throw SimklError.response }
            if !self.stateLoaded {
                let loaded: SimklSyncState
                do { loaded = try await self.storage.load() } catch {
                    self.writable = false
                    throw error
                }
                guard self.revision == current else { throw CancellationError() }
                self.state = loaded
                self.stateLoaded = true
            }
            guard let change else { return }
            var proposed = self.state
            try change(&proposed)
            try await self.storage.save(proposed)
            guard self.revision == current else { throw CancellationError() }
            self.state = proposed
        }
        stateWork = task
        return task
    }

    // MARK: - Syncing

    func synchronize(history: WatchProgressController, force: Bool = false) async {
        await reloadTokensIfNeeded()
        let current = revision
        while let running = syncTask {
            await running.value
            // One cancelled as Vesper left the screen may still be winding down on return, and one nearly
            // done may have missed what was just marked. One cancelled by disconnecting or changing
            // service isn't started again.
            guard running.isCancelled || (force && changedDuringSync), revision == current else { return }
        }
        guard enabled, isConnected, !needsReconnect, writable, syncWatched, force || Date() >= nextSync
        else { return }
        changedDuringSync = false
        let task = Task { [self] in
            isSyncing = true
            defer {
                isSyncing = false
                syncTask = nil
            }
            do {
                try await updateState().value
                try Task.checkCancellation()
                try await checkAccount(revision: current)
                let unmatched = try await flushPending(revision: current)
                try await fetchHistory(into: history, revision: current)
                nextSync = Date().addingTimeInterval(60)
                retryDelay = Self.firstRetryDelay
                retryTask = nil
                error = unmatched ? SimklError.unidentified.localizedDescription : nil
            } catch is CancellationError {} catch SimklError.reconnect {
                // Retrying can't fix a rejected sign-in; it waits for the user to sign in again.
                guard revision == current else { return }
                markNeedsReconnect()
            } catch {
                guard revision == current else { return }
                self.error = error.localizedDescription
                retryLater(history: history)
            }
        }
        syncTask = task
        await task.value
    }

    private func retryLater(history: WatchProgressController) {
        let current = revision, delay = retryDelay
        retryDelay = min(300, delay * 2)
        nextSync = Date().addingTimeInterval(delay)
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.enabled, self.revision == current else { return }
            await self.synchronize(history: history)
        }
    }

    /// Once per sign-in, makes sure what is saved belongs to the account that is connected.
    private func checkAccount(revision current: UUID) async throws {
        guard !checkedAccount else { return }
        let account = try await client.account()
        guard revision == current, enabled else { throw CancellationError() }
        try await updateState { proposed in
            if let old = proposed.accountID, old != account.id { proposed = SimklSyncState() }
            proposed.accountID = account.id
            proposed.accountName = account.name
        }.value
        guard revision == current, enabled else { throw CancellationError() }
        checkedAccount = true
    }

    /// Brings in what was watched elsewhere since last time.
    private func fetchHistory(into history: WatchProgressController, revision current: UUID) async throws {
        let isCurrent = { self.enabled && self.syncWatched && self.revision == current }
        let update = try await client.historyUpdates(from: state)
        try Task.checkCancellation()
        try await updateState().value
        guard isCurrent() else { throw CancellationError() }
        guard await history.mergeSimkl(update.entries, pending: state.pending, shouldApply: { isCurrent() })
        else {
            throw SimklError.response
        }
        guard isCurrent() else { throw CancellationError() }
        try Task.checkCancellation()
        try await updateState { proposed in
            proposed.items = update.state.items
            proposed.activities = update.activities
            proposed.lastSyncedAt = Date()
        }.value
        guard isCurrent() else { throw CancellationError() }
    }

    /// Keep unmatched changes durable without blocking other changes or incoming watch history.
    private func flushPending(revision current: UUID) async throws -> Bool {
        var unmatched = Set<UUID>()
        while let change = state.pending.first(where: { !unmatched.contains($0.id) }) {
            try Task.checkCancellation()
            guard enabled, syncWatched, revision == current else { throw CancellationError() }
            do {
                try await client.setWatched(
                    change.action != .unwatched, media: change.media, videoID: change.videoID)
            } catch SimklError.unidentified {
                unmatched.insert(change.id)
                continue
            }
            try Task.checkCancellation()
            guard enabled, syncWatched, revision == current else { throw CancellationError() }
            try await updateState { $0.pending.removeAll { $0.id == change.id } }.value
        }
        try Task.checkCancellation()
        guard enabled, syncWatched, revision == current else { throw CancellationError() }
        return !unmatched.isEmpty
    }

    // MARK: - Signing in and out

    func startAuthorization() {
        guard writable else {
            error = SimklError.response.localizedDescription
            return
        }
        guard !isConnected || needsReconnect else { return }
        let previous = authorizationTask
        guard previous == nil || previous?.isCancelled == true else { return }
        let id = UUID()
        authorizationID = id
        error = nil
        authorizationTask = Task {
            // A sheet reopened straight after closing waits for the attempt it cancelled.
            await previous?.value
            if !Task.isCancelled { await authorize() }
            if authorizationID == id { authorizationTask = nil }
        }
    }

    func cancelAuthorization() {
        authorizationTask?.cancel()
    }

    private func authorize() async {
        guard writable, !isAuthorizing, !isConnected || needsReconnect else { return }
        let current = revision
        isAuthorizing = true
        error = nil
        defer {
            isAuthorizing = false
            deviceCode = nil
        }
        do {
            if isConnected {
                // Signing in again replaces the rejected sign-in.
                try await client.disconnect()
                isConnected = false
                checkedAccount = false
            }
            try await updateState().value
            let code = try await client.beginAuthorization()
            try Task.checkCancellation()
            guard revision == current else { return }
            deviceCode = code
            try await client.waitForAuthorization(code)
            try Task.checkCancellation()
            guard revision == current else { return }
            isConnected = true
            needsReconnect = false
            lastVerified = Date()
            if let account = try? await client.account(), revision == current { keepName(of: account) }
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    /// Gives up on sending a change.
    func discard(_ id: UUID) {
        let work = updateState { $0.pending.removeAll { $0.id == id } }
        Task {
            do { try await work.value } catch is CancellationError {} catch {
                self.error = error.localizedDescription
            }
        }
    }

    func disconnect() async {
        cancelAuthorization()
        revision = UUID()
        retryTask?.cancel()
        retryTask = nil
        syncTask?.cancel()
        scrobbleDelivery.cancel()
        scrobbleError = nil
        await syncTask?.value
        syncTask = nil
        do {
            try await client.disconnect()
            isConnected = false
            needsReconnect = false
            checkedAccount = false
            nextSync = .distantPast
            try await updateState { $0 = SimklSyncState() }.value
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    // MARK: - Updates while watching

    func receive(
        _ event: TraktScrobbleEvent, media: MediaItem, videoID: String, history: WatchProgressController
    ) {
        guard enabled, isConnected, !needsReconnect, scrobbling, WatchProgress.supports(media) else { return }
        let current = revision
        let completed = event.action == .stop && event.progress >= 80
        if completed {
            // Kept until SIMKL has it, so a finished title still arrives if every try here fails.
            queueWatched(
                TraktHistoryChange(
                    id: event.sessionID, media: media, videoID: media.type == "series" ? videoID : nil,
                    action: .watched))
        }
        scrobbleDelivery.submit(event) { [weak self] in
            guard let self, self.revision == current, self.enabled, self.isConnected, self.scrobbling,
                !self.needsReconnect
            else { throw CancellationError() }
            try await self.client.scrobble(event, media: media, videoID: videoID)
        } succeeded: { [weak self] in
            guard let self, self.revision == current else { return }
            self.scrobbleError = nil
            // The scrobble itself marked the title watched.
            if completed { self.discard(event.sessionID) }
            if event.action == .stop { Task { await self.synchronize(history: history, force: true) } }
        } failed: { [weak self] failure in
            guard let self, self.revision == current else { return }
            if case SimklError.reconnect = failure {
                self.markNeedsReconnect()
            } else {
                self.scrobbleError = failure.localizedDescription
                // A finished title can also go with the watch history.
                if completed { Task { await self.synchronize(history: history, force: true) } }
            }
        }
    }

    /// Waits until every playback update has been sent or given up on.
    func flushScrobbles() async { await scrobbleDelivery.flush() }

    func setWatched(_ watched: Bool, media: MediaItem, videoID: String?) {
        queueWatched(
            TraktHistoryChange(media: media, videoID: videoID, action: watched ? .watched : .unwatched))
    }

    private func queueWatched(_ change: TraktHistoryChange) {
        guard enabled, isConnected, syncWatched else { return }
        changedDuringSync = syncTask != nil
        let work = updateState { try $0.enqueue(change) }
        Task {
            do { try await work.value } catch is CancellationError {} catch {
                self.error = error.localizedDescription
            }
        }
    }
}
