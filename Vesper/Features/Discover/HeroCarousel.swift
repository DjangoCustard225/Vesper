import SwiftUI
import VesperCore

/// The large titles at the top of Discover, which turn by themselves. Their pictures are drawn behind
/// this, by the page's `ImmersiveScrollView`, which follows `horizontalPage`.
struct HeroCarousel: View {
    /// One page in the carousel. The first title repeats after the last, so the carousel can
    /// carry on to it with the same dissolve and then quietly settle back on the real first page.
    struct Page: Identifiable {
        let id: String
        let item: MediaItem
    }

    static func pages(_ items: [MediaItem]) -> [Page] {
        var pages = items.map { Page(id: $0.key, item: $0) }
        if items.count > 1, let first = items.first {
            pages.append(Page(id: first.key + "#loop", item: first))
        }
        return pages
    }

    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let items: [MediaItem]
    let height: CGFloat
    let isLandscape: Bool
    /// Stacks each page's title above its buttons on the left, for a wide window.
    var stacksTitle = false
    var centersTitle = false
    /// The page's side safe-area insets. The carousel spans them so each page is the full screen
    /// width, matching the backdrop behind it.
    var sideInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    /// Space kept free at the bottom for the tab bar when the hero runs behind it.
    var bottomClearance: CGFloat = 0
    let horizontalPage: ImmersiveArtworkPage
    @State private var selection = HeroSelection()
    @State private var presentations: [String: HeroPresentation] = [:]
    @State private var presentationRevision: String?
    /// The title whose description is open. Held here, not in its page, which can be let go of.
    @State private var about: MediaItem?

    private var pages: [Page] { Self.pages(items) }

    var body: some View {
        @Bindable var selection = selection
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                    card(page, index: index)
                }
            }
            .scrollTargetLayout()
        }
        .ignoresSafeArea(.container, edges: .horizontal)
        .scrollTargetBehavior(.paging).scrollPosition(id: $selection.id)
        .scrollIndicators(.hidden).appScrollEdges().frame(height: height)
        .padding(.leading, -sideInsets.leading).padding(.trailing, -sideInsets.trailing)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            (geometry.contentOffset.x + geometry.contentInsets.leading) / max(geometry.containerSize.width, 1)
        } action: { _, page in
            horizontalPage.value = page
        }
        .onScrollPhaseChange { _, phase in
            selection.isScrolling = phase != .idle
            if phase == .idle { leaveRepeatedPage() }
        }
        .onScrollVisibilityChange(threshold: 0.5) { selection.isOnScreen = $0 }
        .onAppear { selection.isOnScreen = true }
        .onDisappear { selection.isOnScreen = false }
        .onChange(of: items.map(\.key), initial: true) { _, keys in
            if !keys.contains(selection.id ?? "") {
                selection.id = keys.first
                horizontalPage.value = 0
            }
        }
        .modifier(
            HeroUpkeep(
                selection: selection, items: items, isLandscape: isLandscape, isPaused: about != nil,
                prepareTitles: prepareTitles)
        )
        .sheet(item: $about) {
            AboutDescriptionView(title: $0.name, facts: $0.factsLine, description: $0.description ?? "")
        }
        .overlay(alignment: .bottom) {
            if items.count > 1 {
                HeroPageDots(items: items, position: horizontalPage, select: select)
                    .padding(.bottom, 4 + bottomClearance)
            }
        }
    }

    private func card(_ page: Page, index: Int) -> some View {
        FeaturedCard(
            item: page.item, presentation: presentation(for: page.item),
            height: height, isLandscape: isLandscape, stacksTitle: stacksTitle, centersTitle: centersTitle,
            sideInsets: sideInsets, bottomClearance: bottomClearance, page: (horizontalPage, index),
            showAbout: { about = $0 }
        )
        .containerRelativeFrame(.horizontal)
        // As in the TV app, pages don't slide: every page stays in place and the carousel's position
        // decides what shows. Only the page on screen takes touches.
        .visualEffect { content, proxy in
            content.offset(x: -proxy.frame(in: .scrollView(axis: .horizontal)).minX)
        }
        .modifier(HeroPageTurn(position: horizontalPage, index: index))
        .id(page.id)
    }

    /// After the last page comes the first again. Having arrived there, settle on the real one. They
    /// look the same, so the switch can't be seen.
    private func leaveRepeatedPage() {
        guard selection.id?.hasSuffix("#loop") == true else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { selection.id = items.first?.key }
    }

    /// A neighbouring page dissolves along the scroll. A distant one dissolves straight across,
    /// rather than flickering through every title between.
    private func select(_ item: MediaItem) {
        guard let target = items.firstIndex(where: { $0.key == item.key }) else { return }
        let current = Int(horizontalPage.value.rounded()) % max(items.count, 1)
        guard target != current else { return }
        if abs(target - current) == 1 && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.7)) { selection.id = item.key }
            return
        }
        horizontalPage.isJumping = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { selection.id = item.key }
        Task { @MainActor [horizontalPage] in
            try? await Task.sleep(for: .seconds(0.6))
            horizontalPage.isJumping = false
        }
    }

    private func presentation(for item: MediaItem) -> HeroPresentation? {
        presentationRevision == store.metadataConfigurationRevision ? presentations[item.key] : nil
    }

    private func prepareTitles() async {
        let revision = store.metadataConfigurationRevision
        if presentationRevision != revision {
            presentations = [:]
            presentationRevision = revision
        }
        let keys = Set(items.map(\.key))
        presentations = presentations.filter { keys.contains($0.key) }
        let current = items.firstIndex { $0.key == selection.key(in: items) } ?? 0
        let pending = (Array(items.dropFirst(current)) + Array(items.prefix(current)))
            .filter {
                presentations[$0.key] == nil
                    || presentations[$0.key]?.metadataRevision
                        != store.metadataRevision(for: [store.detailsCacheID($0)])
            }
        // Prepare nearby titles first, with at most three metadata/logo loads at once.
        await withTaskGroup(of: (String, HeroPresentation).self) { group in
            var remaining = pending.makeIterator()
            for _ in 0..<3 {
                if let item = remaining.next() { group.addTask { await prepare(item) } }
            }
            while let (key, presentation) = await group.next() {
                guard !Task.isCancelled, store.metadataConfigurationRevision == revision else {
                    group.cancelAll()
                    return
                }
                presentations[key] = presentation
                if let item = remaining.next() { group.addTask { await prepare(item) } }
            }
        }
    }

    private func prepare(_ item: MediaItem) async -> (String, HeroPresentation) {
        let priority: ArtworkPriority = item.key == selection.key(in: items) ? .visible : .prefetch
        return (item.key, await HeroPresentation.prepare(item, store: store, priority: priority))
    }
}

/// Where the carousel is and whether it's moving. Apart from the carousel's own state, so a swipe
/// starting, turning a page and coming to rest doesn't build every page again.
@MainActor @Observable
final class HeroSelection {
    var id: String?
    /// True while the carousel is being dragged or is settling, which holds off the next advance.
    var isScrolling = false
    var isOnScreen = false

    /// The title on screen, with the repeat of the first page counted as the first.
    func key(in items: [MediaItem]) -> String? {
        guard let id else { return items.first?.key }
        return id.hasSuffix("#loop") ? items.first?.key : id
    }
}
