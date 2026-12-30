import SwiftUI
import VesperCore

/// A poster's pop-up, as in Apple's TV app: the title's backdrop with its year, genre, rating and
/// synopsis, and its options beside it.
struct MediaContextMenu: ViewModifier {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    var onViewDetails: ((MediaItem) -> Void)? = nil

    func body(content: Content) -> some View {
        content.titlePreview(cornerRadius: Design.posterCornerRadius) {
            TitlePreviewContent(
                artwork: nonEmpty(item.poster) ?? nonEmpty(item.background),
                artworkAspect: nonEmpty(item.poster) == nil ? 16 / 9 : 2 / 3, title: item.name,
                details: Self.facts(item))
        } actions: {
            var actions: [TitlePreviewAction] = []
            if let onViewDetails {
                actions.append(
                    TitlePreviewAction(title: "View Details", systemImage: "info.circle") {
                        onViewDetails(item)
                    })
            }
            return actions + MediaMenuActions.actions(for: item, store: store)
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        value.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The year and the first genre, as the TV app shows them. Series list a span such as
    /// "2019–2023"; the first year is enough here.
    static func facts(_ item: MediaItem) -> [String?] {
        let year = item.releaseInfo?.prefix { $0.isNumber }
        return [year.map(String.init), item.genres?.first]
    }
}

/// A title's own options, offered in its pop-up and in its cards' options menus.
struct MediaMenuActions: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem

    var body: some View {
        ForEach(Self.actions(for: item, store: store)) { action in
            Button(action.title, systemImage: action.systemImage, action: action.perform)
        }
    }

    static func actions(for item: MediaItem, store: AppStore) -> [TitlePreviewAction] {
        var actions: [TitlePreviewAction] = []
        if WatchProgress.supports(item) {
            actions.append(
                .toggleWatched(store.isWatched(item)) { watched in
                    AppTips.usedTitleOptions()
                    store.setWatchedAskingFirst(watched, for: item)
                })
        }
        return actions + [.toggleLibrary(item, store: store)]
    }
}

/// Asks before a show is marked as unwatched.
struct ForgetShowConfirmation: ViewModifier {
    @Environment(AppStore.self) private var store
    /// False while a page covers this one, which asks instead.
    var isActive = true

    func body(content: Content) -> some View {
        let isAsking = Binding(
            get: { isActive && store.showToForget != nil }, set: { if !$0 { store.showToForget = nil } })
        content.alert(
            "Mark \(store.showToForget?.name ?? "this show") as unwatched?", isPresented: isAsking,
            presenting: store.showToForget
        ) { show in
            Button("Mark as Unwatched", role: .destructive) { store.markWatched(false, show) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(
                "Every episode you’ve watched is removed from your history"
                    + (store.syncedService.map { ", here and on \($0)." } ?? "."))
        }
    }
}

extension TitlePreviewAction {
    @MainActor static func toggleLibrary(_ item: MediaItem, store: AppStore) -> TitlePreviewAction {
        let saved = store.contains(item)
        return TitlePreviewAction(
            title: saved ? "Remove from Library" : "Add to Library", systemImage: saved ? "minus" : "plus"
        ) {
            Haptics.play(saved ? .light : .success)
            AppTips.usedTitleOptions()
            store.toggleLibrary(item)
        }
    }

    @MainActor static func toggleWatched(
        _ watched: Bool, set: @escaping @MainActor (Bool) -> Void
    ) -> TitlePreviewAction {
        TitlePreviewAction(
            title: watched ? "Mark as Unwatched" : "Mark as Watched",
            systemImage: watched ? "circle" : "checkmark.circle"
        ) {
            Haptics.play(watched ? .light : .success)
            set(!watched)
        }
    }
}
