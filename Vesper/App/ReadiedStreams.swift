import Foundation
import VesperCore

/// One video's sources, asked for before they are needed.
@MainActor final class ReadiedStreams {
    /// Links from add-ons can expire, so older results are not used.
    private static let lifetime: TimeInterval = 60

    let key: String
    private let startedAt = Date()
    private var latest = StreamResults()
    private var onUpdate: (@MainActor @Sendable (StreamResults) -> Void)?
    private var task: Task<StreamResults, Never>?

    init(
        key: String,
        load:
            @escaping @MainActor (@escaping @MainActor @Sendable (StreamResults) -> Void) async ->
            StreamResults
    ) {
        self.key = key
        task = Task { [weak self] in
            await load { partial in
                self?.latest = partial
                self?.onUpdate?(partial)
            }
        }
    }

    deinit { task?.cancel() }

    func isUsable(for key: String) -> Bool {
        self.key == key && Date().timeIntervalSince(startedAt) < Self.lifetime
    }

    /// What was found, reporting what is there already and then the rest as it arrives. Nil if it is
    /// too old or found nothing, so the add-ons are asked again.
    func results(onUpdate: (@MainActor @Sendable (StreamResults) -> Void)?) async -> StreamResults? {
        guard isUsable(for: key), let task else { return nil }
        self.onUpdate = onUpdate
        if !latest.options.isEmpty { onUpdate?(latest) }
        let results = await task.value
        return results.options.isEmpty ? nil : results
    }
}
