import AppIntents
import Foundation

/// Links the shortcuts below open. They use the widget scheme, so `RootView` handles them in one place.
enum AppShortcutLink {
    static let searchHost = "search"

    static func search(_ query: String) -> URL {
        var components = URLComponents()
        components.scheme = WidgetLink.scheme
        components.host = searchHost
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.url ?? WidgetLink.resumeLatest
    }
}

/// Resumes the latest Continue Watching title, the same as the Control Center control.
struct ResumeWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Watching"
    static let description = IntentDescription("Continues the last thing you watched in Vesper.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(WidgetLink.resumeLatest))
    }
}

/// Opens Search with the words already filled in.
struct SearchVesperIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Vesper"
    static let description = IntentDescription("Searches Vesper for movies and shows.")

    @Parameter(title: "Search For", requestValueDialog: "What would you like to find?")
    var query: String

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(AppShortcutLink.search(query)))
    }
}

/// Siri phrases and Spotlight actions, available without any setup.
struct VesperShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ResumeWatchingIntent(),
            phrases: ["Resume watching in \(.applicationName)", "Continue watching in \(.applicationName)"],
            shortTitle: "Resume Watching", systemImageName: "play.fill")
        AppShortcut(
            intent: SearchVesperIntent(),
            phrases: ["Search \(.applicationName)", "Find something in \(.applicationName)"],
            shortTitle: "Search", systemImageName: "magnifyingglass")
    }
}
