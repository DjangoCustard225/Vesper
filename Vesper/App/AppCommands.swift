import SwiftUI

/// Where the Go menu can take the front window.
enum AppDestination { case discover, library, settings, search }

/// The front window's way to move between its tabs, for menu bar commands.
struct AppNavigation {
    let go: (AppDestination) -> Void
}

extension FocusedValues {
    @Entry var appNavigation: AppNavigation?
}

/// The Go menu: in the iPadOS menu bar and in the list of shortcuts shown by holding ⌘ on a
/// hardware keyboard.
struct AppCommands: Commands {
    @FocusedValue(\.appNavigation) private var navigation

    var body: some Commands {
        CommandMenu("Go") {
            item("Discover", .discover, key: "1")
            item("Library", .library, key: "2")
            item("Settings", .settings, key: "3")
            Divider()
            item("Search", .search, key: "f")
        }
    }

    private func item(_ title: String, _ destination: AppDestination, key: KeyEquivalent) -> some View {
        Button(title) { navigation?.go(destination) }
            .keyboardShortcut(key, modifiers: .command)
            .disabled(navigation == nil)
    }
}
