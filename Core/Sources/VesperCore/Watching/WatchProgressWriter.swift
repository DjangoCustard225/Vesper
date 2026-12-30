import Foundation

/// Serializes progress writes away from the main actor.
public actor WatchProgressWriter {
    private let repository: WatchProgressRepository
    /// What the file holds, as this writer last wrote it. The next save makes it the backup directly.
    /// It starts empty, so the first save after launch checks the file on disk as before.
    private var written: Data?

    public init(repository: WatchProgressRepository) { self.repository = repository }

    public func save(_ state: WatchProgress) throws {
        // A failed save leaves the file as it was, and `written` with it.
        written = try repository.save(state, replacing: written)
    }
}
