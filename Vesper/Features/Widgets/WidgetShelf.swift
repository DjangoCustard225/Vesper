import Foundation

// The widget extension can't import the app, so this file is compiled into both. The two copies,
// Vesper/Features/Widgets/WidgetShelf.swift and VesperWidgets/WidgetShelf.swift, must stay identical;
// GenerateXcodeProject.swift checks this.

/// What the Home Screen widgets show, written by the app into the shared App Group container.
struct WidgetShelf: Codable, Equatable {
    struct Item: Codable, Equatable {
        var id: String
        var type: String
        var title: String
        /// Episode label and title, or time left for a movie.
        var subtitle: String?
        /// Short episode label, such as "S1 · E2".
        var episodeLabel: String?
        /// The short line on a picture: "S1 · E2 · 20m" in Continue Watching, "S1 · E2" in Up Next.
        var caption: String?
        var season: Int?
        var episode: Int?
        /// Watched fraction, 0...1, for Continue Watching.
        var progress: Double?
        /// Artwork file names inside the shelf directory.
        var backdropImage: String?
        var posterImage: String?
        /// The title's logo, drawn over the backdrop.
        var logoImage: String?
        /// Where the logo and a backdrop without a printed title came from, so the app needn't ask again.
        var logoURL: String?
        var plainBackdropURL: String?
        /// Remote poster, passed back to the app so the title page has artwork while it loads.
        var posterURL: String?
        /// The title's media key, used to resume it.
        var key: String
        /// When the title was last played or marked.
        var updatedAt: Date?
        /// Air date of an Up Next episode.
        var released: Date?
    }

    struct Catalog: Codable, Equatable {
        var id: String
        var title: String
        var items: [Item]
    }

    var continueWatching: [Item] = []
    var upNext: [Item] = []
    var library: [Item] = []
    /// The first Home catalogs, for the configurable shelf widget.
    var catalogs: [Catalog] = []

    static let fileName = "widget-shelf.json"

    /// Whether Vesper has saved a shelf yet.
    static var isPublished: Bool {
        guard let directory = SharedContainer.shelfDirectory else { return false }
        return FileManager.default.fileExists(atPath: directory.appending(path: fileName).path)
    }

    static func load() -> WidgetShelf {
        guard let directory = SharedContainer.shelfDirectory,
            let data = try? Data(contentsOf: directory.appending(path: fileName)),
            let shelf = try? JSONDecoder().decode(WidgetShelf.self, from: data)
        else { return WidgetShelf() }
        return shelf
    }

    func save() throws {
        guard let directory = SharedContainer.shelfDirectory else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(
            to: directory.appending(path: Self.fileName), options: .atomic)
    }
}

extension WidgetShelf {
    // Missing lists decode as empty so a file from another version still loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        continueWatching = try container.decodeIfPresent([Item].self, forKey: .continueWatching) ?? []
        upNext = try container.decodeIfPresent([Item].self, forKey: .upNext) ?? []
        library = try container.decodeIfPresent([Item].self, forKey: .library) ?? []
        catalogs = try container.decodeIfPresent([Catalog].self, forKey: .catalogs) ?? []
    }
}

/// Links from the widgets into the app.
enum WidgetLink {
    static let scheme = "vesper"

    enum Action: String {
        /// Opens the title page.
        case title
        /// Resumes a Continue Watching title, or the latest one when no title is given.
        case resume
        /// Plays the next episode of a show.
        case play
    }

    static let resumeLatest = URL(string: "vesper://resume")!

    static func url(_ action: Action, for item: WidgetShelf.Item) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = action.rawValue
        components.queryItems =
            [
                URLQueryItem(name: "type", value: item.type), URLQueryItem(name: "id", value: item.id),
                URLQueryItem(name: "name", value: item.title), URLQueryItem(name: "key", value: item.key),
            ] + (item.posterURL.map { [URLQueryItem(name: "poster", value: $0)] } ?? [])
        return components.url!
    }
}

/// Locates the App Group shared with the widget extension.
///
/// Sideloading tools don't always keep Vesper's own group. AltStore and SideStore rename it and list the
/// new names under `ALTAppGroups` in Info.plist; tools that sign with a certificate, such as Feather,
/// give the app whichever groups its provisioning profile has. Both are read here. Without any group,
/// as in LiveContainer, there is no container and the widgets say so.
enum SharedContainer {
    static let defaultGroup = "group.app.vesper"

    /// The app and the widgets work this out from the same files, so they agree on the folder.
    static let shelfDirectory: URL? = {
        for group in groups {
            guard
                let container = FileManager.default.containerURL(
                    forSecurityApplicationGroupIdentifier: group)
            else { continue }
            // Apps signed with the same certificate can share another group, so the folder is named there.
            let folder = group.contains("app.vesper") ? "Widgets" : "Vesper Widgets"
            return container.appending(path: folder, directoryHint: .isDirectory)
        }
        return nil
    }()

    /// Groups both the app and the widgets were signed with, then any other they might open.
    private static var groups: [String] {
        var app = Bundle.main.bundleURL
        // An extension lives at Vesper.app/PlugIns/Name.appex.
        if app.pathExtension == "appex" { app = app.deletingLastPathComponent().deletingLastPathComponent() }
        let widgets = app.appending(path: "PlugIns/VesperWidgets.appex", directoryHint: .isDirectory)
        let lists = [app, widgets].map(signedGroups).filter { !$0.isEmpty }
        let all = lists.flatMap { $0 } + [defaultGroup]
        return all.filter { group in lists.allSatisfy { $0.contains(group) } } + all
    }

    private static func signedGroups(in bundle: URL) -> [String] {
        let renamed = Bundle(url: bundle)?.object(forInfoDictionaryKey: "ALTAppGroups") as? [String]
        return ((renamed ?? []) + profileGroups(in: bundle)).filter { !$0.contains("*") }
    }

    /// The groups in the bundle's provisioning profile, a signed file with a property list inside.
    private static func profileGroups(in bundle: URL) -> [String] {
        guard let data = try? Data(contentsOf: bundle.appending(path: "embedded.mobileprovision")),
            let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
            let profile = try? PropertyListSerialization.propertyList(
                from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
            let entitlements = profile["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }
}
