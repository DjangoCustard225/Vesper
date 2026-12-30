import Foundation
import VesperCore

/// Title page models readied in the background, handed to the page that opens the title.
@MainActor enum PreparedTitleModels {
    private static var models: [(key: String, model: DetailLoadingController)] = []

    static func keep(_ model: DetailLoadingController, for key: String) {
        models.removeAll { $0.key == key }
        models.append((key, model))
        if models.count > 24 { models.removeFirst(models.count - 24) }
    }

    /// The readied model for a title, if any. A page is built several times before it opens, so it
    /// is only handed over, by `release`, once a page shows it.
    static func model(for key: String) -> DetailLoadingController? {
        models.last { $0.key == key }?.model
    }

    /// The page showing this model owns it now, so another page for the title starts its own.
    static func release(_ model: DetailLoadingController) { models.removeAll { $0.model === model } }

    static func has(_ key: String) -> Bool { models.contains { $0.key == key } }

    static func remove(_ keys: Set<String>) { models.removeAll { keys.contains($0.key) } }

    static func removeAll() { models.removeAll() }
}

/// Holds a title page's model. It is chosen when the page is first drawn, not when its value is
/// built: a link builds its page ahead of time, often before the title has been readied.
@MainActor final class DetailModelSlot {
    private var model: DetailLoadingController?
    /// The model came readied and already loaded, until the page's own load confirms it.
    var preparedAhead = false

    func model(item: MediaItem, startPlayback: Bool, resumeRecord: WatchRecord?) -> DetailLoadingController {
        if let model { return model }
        let prepared =
            startPlayback || resumeRecord != nil ? nil : PreparedTitleModels.model(for: item.key)
        let chosen =
            prepared
            ?? DetailLoadingController(item: item, startPlayback: startPlayback, resumeRecord: resumeRecord)
        model = chosen
        preparedAhead = prepared != nil
        return chosen
    }
}
