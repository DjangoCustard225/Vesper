import Foundation
import Observation

public struct StreamOption: Identifiable, Sendable {
    public let id: String
    public let addonName: String
    public let source: StreamSource
    public var provider: InstalledAddon?
    public let nzbRelease: NZBRelease?
    public var fetchedAt: Date

    public init(
        addonName: String, source: StreamSource, provider: InstalledAddon? = nil, fetchedAt: Date = Date(),
        nzbRelease: NZBRelease? = nil
    ) {
        id = StreamPolicy.identity(source)
        self.addonName = addonName
        self.source = source
        self.provider = provider
        self.nzbRelease = nzbRelease
        self.fetchedAt = fetchedAt
    }
}

public struct StreamResults: Sendable {
    public var options: [StreamOption]
    public var failures: [String]
    /// How many were left out because Vesper can't play their kind.
    public var unplayable = 0

    public init(options: [StreamOption] = [], failures: [String] = [], unplayable: Int = 0) {
        self.options = options
        self.failures = failures
        self.unplayable = unplayable
    }

    public func playable() -> StreamResults {
        var seen = Set<String>(), skipped = 0
        let supported = options.filter {
            guard StreamPolicy.isPlayable($0.source) else {
                skipped += 1
                return false
            }
            return seen.insert($0.id).inserted
        }
        return StreamResults(options: supported, failures: failures, unplayable: unplayable + skipped)
    }
}

@MainActor @Observable
public final class StreamLoadingController {
    public private(set) var result = StreamResults()
    public private(set) var loading = true
    /// Whether any add-on has yet to answer. `loading` ends with the first sources, to show them.
    public private(set) var searching = true
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var key: String?

    public init() {}

    public func cancel() {
        generation = UUID()
        request?.cancel()
        request = nil
        loading = false
        searching = false
    }

    /// Lets go of another video's sources before this one's are asked for, so they can't be taken for its.
    public func expect(key: String) {
        guard self.key != key else { return }
        cancel()
        result = StreamResults()
        self.key = key
        loading = true
        searching = true
    }

    public func load(
        key: String,
        fetch: @escaping @MainActor (@escaping @MainActor (StreamResults) -> Void) async -> StreamResults
    ) async {
        cancel()
        if self.key != key {
            result = StreamResults()
            self.key = key
        }
        let current = generation
        loading = true
        searching = true
        let task = Task {
            let next = await fetch { partial in
                guard self.generation == current, !Task.isCancelled, !partial.options.isEmpty else { return }
                self.result = partial
                self.loading = false
            }
            guard self.generation == current, !Task.isCancelled else { return }
            self.result = next
            self.loading = false
            self.searching = false
            self.request = nil
        }
        request = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if generation == current {
            loading = false
            searching = false
        }
    }
}
