import SwiftUI
import UIKit
import VesperCore

struct HeroPresentation {
    let media: MediaItem
    let titleImage: Image?
    let metadataRevision: String
    /// A backdrop without the title printed on it, when one was asked for and is ready to show.
    var textlessBackdropURL: String? = nil

    /// `textlessBackdrop` also loads a title-free backdrop alongside the logo, so artwork that
    /// carries a title overlay can switch to it in the same moment the title appears.
    @MainActor static func prepare(
        _ item: MediaItem, store: AppStore, priority: ArtworkPriority = .visible,
        textlessBackdrop: Bool = false
    ) async -> HeroPresentation {
        var media = item
        var image: Image?
        var backdrop: String?
        if let details = try? await store.enrichedMetadata(for: item), !Task.isCancelled {
            media = details.applying(to: item)
            media.poster = item.poster
            media.background = item.background
            let logoURL = details.titleLogoURL.flatMap { try? AddonURL.http($0) }
            let backdropURL =
                textlessBackdrop && details.textlessBackdropURL != item.background
                ? details.textlessBackdropURL.flatMap { try? AddonURL.http($0) } : nil
            // Both load at once; a backdrop that fails keeps the card on its current artwork.
            async let logo = logoURL.asyncMap {
                try? await ArtworkPipeline.shared.image(for: $0, priority: priority)
            }
            async let plain = backdropURL.asyncMap {
                try? await ArtworkPipeline.shared.image(for: $0, priority: priority)
            }
            let (loadedLogo, loadedBackdrop) = await (logo, plain)
            if !Task.isCancelled {
                image = loadedLogo.flatMap { $0 }.map(Image.init(uiImage:))
                if loadedBackdrop.flatMap({ $0 }) != nil { backdrop = details.textlessBackdropURL }
            }
        }
        return HeroPresentation(
            media: media, titleImage: image,
            metadataRevision: store.metadataRevision(for: [store.detailsCacheID(item)]),
            textlessBackdropURL: backdrop)
    }
}

extension Optional {
    fileprivate func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}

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
    @State private var selectedID: String?
    @State private var presentations: [String: HeroPresentation] = [:]
    @State private var presentationRevision: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// True while the carousel is being dragged or is settling, which holds off the next advance.
    @State private var scrolling = false
    @State private var onScreen = false

    /// Pages turn by themselves only while someone can see them and isn't touching them.
    private var advances: Bool {
        items.count > 1 && onScreen && !scrolling && scenePhase == .active && !reduceMotion && !voiceOver
    }

    private var pages: [Page] { Self.pages(items) }

    /// The page on screen, with the repeat of the first page counted as the first.
    private var currentKey: String? {
        guard let selectedID else { return items.first?.key }
        return selectedID.hasSuffix("#loop") ? items.first?.key : selectedID
    }

    /// The current page's title and its neighbours, the ones most likely to be opened.
    private var nearbyItems: [MediaItem] {
        guard let index = items.firstIndex(where: { $0.key == currentKey }) else { return [] }
        return [0, 1, -1].map { items[(index + $0 + items.count) % items.count] }
    }

    /// Every page's artwork, nearest first, so a swipe never dissolves into an empty frame.
    private var nearbyArtwork: [URL] {
        guard !items.isEmpty else { return [] }
        let index = items.firstIndex { $0.key == currentKey } ?? 0
        let ordered = items.indices.sorted {
            let first = min(abs($0 - index), items.count - abs($0 - index))
            let second = min(abs($1 - index), items.count - abs($1 - index))
            return first == second ? $0 < $1 : first < second
        }
        return ordered.map { items[$0] }.compactMap {
            ($0.type == "series" ? ($0.poster ?? $0.background) : ($0.background ?? $0.poster)).flatMap {
                try? AddonURL.http($0)
            }
        }
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                    let isCurrent = page.id == (selectedID ?? pages.first?.id)
                    FeaturedCard(
                        item: page.item, presentation: presentation(for: page.item),
                        height: height, isLandscape: isLandscape, stacksTitle: stacksTitle,
                        centersTitle: centersTitle,
                        sideInsets: sideInsets,
                        bottomClearance: bottomClearance, page: (horizontalPage, index)
                    )
                    .containerRelativeFrame(.horizontal)
                    // As in the TV app, pages don't slide: every page stays in place and the
                    // carousel's position decides what shows. Only the page on screen takes touches.
                    .visualEffect { content, proxy in
                        content.offset(x: -proxy.frame(in: .scrollView(axis: .horizontal)).minX)
                    }
                    .zIndex(isCurrent ? 1 : 0)
                    .allowsHitTesting(isCurrent)
                    .accessibilityHidden(!isCurrent)
                    .id(page.id)
                }
            }.scrollTargetLayout()
        }
        .ignoresSafeArea(.container, edges: .horizontal)
        .scrollTargetBehavior(.paging).scrollPosition(id: $selectedID)
        .scrollIndicators(.hidden).appScrollEdges().frame(height: height)
        .padding(.leading, -sideInsets.leading).padding(.trailing, -sideInsets.trailing)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            (geometry.contentOffset.x + geometry.contentInsets.leading) / max(geometry.containerSize.width, 1)
        } action: { _, page in
            horizontalPage.value = page
        }
        .onChange(of: items.map(\.key), initial: true) { _, keys in
            if !keys.contains(selectedID ?? "") {
                selectedID = keys.first
                horizontalPage.value = 0
            }
        }
        .onScrollPhaseChange { _, phase in
            scrolling = phase != .idle
            // Arriving on the repeat of the first page, settle on the real one. They look the
            // same, so the switch can't be seen.
            if phase == .idle, selectedID?.hasSuffix("#loop") == true {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { selectedID = items.first?.key }
            }
        }
        .task(
            id: (selectedID ?? "") + "|" + items.map(\.key).joined(separator: "|")
                + store.metadataConfigurationRevision
                + store.metadataRevision(for: items.map { store.detailsCacheID($0) })
        ) { await prepareTitles() }
        .prefetchArtwork(nearbyArtwork)
        .preparesTitlePages(nearbyItems)
        .onScrollVisibilityChange(threshold: 0.5) { onScreen = $0 }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        // Any page change, by hand or by timer, restarts the wait.
        .task(id: "\(selectedID ?? ""):\(advances)") {
            guard advances else { return }
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled, advances else { return }
            // The last page moves on to the repeat of the first, so the carousel keeps going
            // forward rather than rewinding through every title.
            let index = pages.firstIndex { $0.id == selectedID } ?? 0
            // A steady scroll: the dissolve itself eases in and out.
            withAnimation(.linear(duration: 1.1)) { selectedID = pages[min(index + 1, pages.count - 1)].id }
        }
        .overlay(alignment: .bottom) {
            if items.count > 1 {
                HeroPageDots(items: items, position: horizontalPage, select: select)
                    .padding(.bottom, 4 + bottomClearance)
            }
        }
    }

    /// A neighbouring page dissolves along the scroll. A distant one dissolves straight across,
    /// rather than flickering through every title between.
    private func select(_ item: MediaItem) {
        guard let target = items.firstIndex(where: { $0.key == item.key }) else { return }
        let current = Int(horizontalPage.value.rounded()) % max(items.count, 1)
        guard target != current else { return }
        if abs(target - current) == 1 && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.7)) { selectedID = item.key }
            return
        }
        horizontalPage.isJumping = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { selectedID = item.key }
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
        let current = items.firstIndex { $0.key == currentKey } ?? 0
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
        let priority: ArtworkPriority = item.key == currentKey ? .visible : .prefetch
        return (item.key, await HeroPresentation.prepare(item, store: store, priority: priority))
    }
}

/// The easing shared by the hero's titles and artwork as one page dissolves into the next.
enum HeroDissolve {
    /// Smoothstep: gentle at both ends, so a dissolve starts and settles softly.
    static func eased(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

/// Fades part of a hero page by how far the carousel is from it.
struct HeroPageFade: ViewModifier {
    enum Style {
        /// Eases out over the first half of a swipe, and the next page's eases in over the second.
        case dissolve
        /// Fully shown on the nearer page only, so solid buttons trade places unseen at the midpoint.
        case swap
    }

    let position: ImmersiveArtworkPage
    let index: Int
    let style: Style

    func body(content: Content) -> some View {
        // Reading the position here keeps per-frame updates inside this modifier.
        let distance = abs(position.value - CGFloat(index))
        let opacity =
            switch style {
            case .dissolve: 1 - HeroDissolve.eased(distance * 2)
            case .swap: distance < 0.5 ? 1.0 : 0
            }
        content.opacity(opacity)
            .animation(position.isJumping ? .easeInOut(duration: 0.45) : nil, value: opacity)
    }
}

/// The hero's page dots. They follow the swipe, lighting the page nearer the finger.
private struct HeroPageDots: View {
    let items: [MediaItem]
    let position: ImmersiveArtworkPage
    let select: (MediaItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = Int(max(0, position.value).rounded()) % items.count
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                Button {
                    select(item)
                } label: {
                    Circle()
                        .fill(.white.opacity(index == current ? 1 : 0.35))
                        .frame(width: 5, height: 5).padding(.horizontal, 3).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page \(index + 1) of \(items.count), \(item.name)")
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: current)
    }
}
