import SwiftUI
import VesperCore

/// What goes on around the carousel: titles and pictures are readied, and pages turn by themselves. It
/// follows the page on screen in place of the carousel, whose pages stay as they are.
struct HeroUpkeep: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let selection: HeroSelection
    let items: [MediaItem]
    let isLandscape: Bool
    /// A title's description is open.
    let isPaused: Bool
    let prepareTitles: () async -> Void

    /// Pages turn by themselves only while someone can see them and isn't touching them, and not while
    /// the device is saving power.
    private var advances: Bool {
        items.count > 1 && selection.isOnScreen && !selection.isScrolling && !isPaused
            && scenePhase == .active && !reduceMotion && !voiceOver && !PowerSaving.shared.isOn
    }

    /// The current page's title and its neighbours, the ones most likely to be opened.
    private var nearbyItems: [MediaItem] {
        let key = selection.key(in: items)
        guard let index = items.firstIndex(where: { $0.key == key }) else { return [] }
        return [0, 1, -1].map { items[(index + $0 + items.count) % items.count] }
    }

    /// Every page's artwork, nearest first, so a swipe never dissolves into an empty frame.
    private var nearbyArtwork: [URL] {
        guard !items.isEmpty else { return [] }
        let key = selection.key(in: items)
        let index = items.firstIndex { $0.key == key } ?? 0
        let ordered = items.indices.sorted {
            let first = min(abs($0 - index), items.count - abs($0 - index))
            let second = min(abs($1 - index), items.count - abs($1 - index))
            return first == second ? $0 < $1 : first < second
        }
        // In Low Data Mode, only the page on screen and the next.
        let wanted = NetworkRecovery.shared.prefetchReach > 0 ? ordered : Array(ordered.prefix(2))
        return wanted.map { items[$0] }.compactMap {
            // A landscape hero always shows the backdrop; an upright one shows a series' poster.
            ($0.type == "series" && !isLandscape
                ? ($0.poster ?? $0.background) : ($0.background ?? $0.poster)).flatMap(ArtworkURL.http)
        }
    }

    func body(content: Content) -> some View {
        content
            .task(
                id: (selection.id ?? "") + "|" + items.map(\.key).joined(separator: "|")
                    + store.metadataConfigurationRevision
                    + store.metadataRevision(for: items.map { store.detailsCacheID($0) })
            ) { await prepareTitles() }
            .prefetchArtwork(nearbyArtwork)
            .preparesTitlePages(nearbyItems)
            // Any page change, by hand or by timer, restarts the wait.
            .task(id: "\(selection.id ?? ""):\(advances)") {
                guard advances else { return }
                // Under a sheet or the player nobody sees it turn, so it waits for them to go.
                repeat {
                    try? await Task.sleep(for: .seconds(7))
                    guard !Task.isCancelled, advances else { return }
                } while PageCover.isShowing
                // The last page moves on to the repeat of the first, so the carousel keeps going
                // forward rather than rewinding through every title.
                let pages = HeroCarousel.pages(items)
                let index = pages.firstIndex { $0.id == selection.id } ?? 0
                // A steady scroll: the dissolve itself eases in and out.
                withAnimation(.linear(duration: 1.1)) {
                    selection.id = pages[min(index + 1, pages.count - 1)].id
                }
            }
    }
}
