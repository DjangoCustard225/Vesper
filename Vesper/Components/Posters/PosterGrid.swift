import SwiftUI
import VesperCore

struct PosterCard: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    var width: CGFloat? = nil
    /// Known by the row or grid, so a card doesn't measure itself. Nil until a grid has its width.
    let decodeSize: ArtworkDecodeSize?
    var showsDownloadProgress = false

    private var watched: Bool { WatchProgress.supports(item) && store.isWatched(item) }
    private var downloaded: Bool { store.downloads.hasCompletedTitle(item) }

    var body: some View {
        let watched = watched, downloaded = downloaded
        Color.clear.aspectRatio(2 / 3, contentMode: .fit)
            .overlay { PosterPicture(url: item.poster, size: decodeSize) }
            .overlay(alignment: .topTrailing) {
                if watched {
                    WatchedBadge().padding(8).transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .overlay(alignment: .topLeading) {
                PosterDownloadBadge(item: item, downloaded: downloaded, showsProgress: showsDownloadProgress)
                    .padding(8)
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(.interaction, Rectangle())
            .modifier(
                PosterAccessibility(
                    item: item, watched: watched, downloaded: downloaded,
                    showsDownloadProgress: showsDownloadProgress))
    }
}

/// Spoken from the card itself. Only the Library's posters, which follow a download, need more.
private struct PosterAccessibility: ViewModifier {
    let item: MediaItem
    let watched: Bool
    let downloaded: Bool
    let showsDownloadProgress: Bool

    func body(content: Content) -> some View {
        if showsDownloadProgress {
            content.accessibilityRepresentation {
                LibraryPosterAccessibility(item: item, watched: watched, downloaded: downloaded)
            }
        } else {
            content.accessibilityElement(children: .ignore).accessibilityLabel(item.name)
                .accessibilityValue(
                    [
                        item.releaseInfo ?? item.typeLabel, watched ? "Watched" : nil,
                        downloaded ? "Downloaded" : nil,
                    ].compactMap { $0 }.joined(separator: ", "))
        }
    }
}

struct WatchedBadge: View {
    var body: some View { MediaStatusBadge(systemImage: "checkmark") }
}

struct DownloadedBadge: View {
    var body: some View { MediaStatusBadge(systemImage: "arrow.down") }
}

private struct MediaStatusBadge: View {
    let systemImage: String
    var body: some View {
        Image(systemName: systemImage).font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white).frame(width: 28, height: 28)
            // A plain translucent disc: a material behind every badge blurs live on each scroll frame.
            .background(Circle().fill(.black.opacity(0.5)))
            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct MediaGrid: View {
    let items: [MediaItem]
    var onNearEnd: (() -> Void)? = nil
    var onSelect: ((MediaItem) -> Void)? = nil
    var onViewDetails: ((MediaItem) -> Void)? = nil
    var showsDownloadProgress = false
    @State private var prefetch = ArtworkPrefetchState()
    @Environment(\.displayScale) private var displayScale
    @State private var availableWidth: CGFloat = 0
    @Environment(\.posterWidth) private var posterWidth

    private var decodeSize: ArtworkDecodeSize? {
        Self.decodeSize(availableWidth: availableWidth, posterWidth: posterWidth, scale: displayScale)
    }

    /// Also for readying a grid's posters before it's on screen, which only helps at the size it will use.
    static func decodeSize(availableWidth: CGFloat, posterWidth: CGFloat, scale: CGFloat)
        -> ArtworkDecodeSize?
    {
        guard availableWidth > 0 else { return nil }
        let count = max(
            1, floor((availableWidth + Design.posterSpacing) / (posterWidth + Design.posterSpacing)))
        let width = min(posterWidth * 1.4, (availableWidth - Design.posterSpacing * (count - 1)) / count)
        return PosterFinish.size(width: width, scale: scale)
    }

    var body: some View {
        let decodeSize = decodeSize
        LazyVGrid(columns: Design.columns(posterWidth: posterWidth), alignment: .leading, spacing: 16) {
            ForEach(items, id: \.key) { item in
                Group {
                    if let onSelect {
                        Button {
                            onSelect(item)
                        } label: {
                            PosterCard(
                                item: item, decodeSize: decodeSize,
                                showsDownloadProgress: showsDownloadProgress)
                        }
                    } else {
                        NavigationLink {
                            TitlePage(item: item)
                        } label: {
                            PosterCard(
                                item: item, decodeSize: decodeSize,
                                showsDownloadProgress: showsDownloadProgress)
                        }
                    }
                }.buttonStyle(.menuCard).pointerLift()
                    .modifier(MediaContextMenu(item: item, onViewDetails: onViewDetails))
                    .onAppear {
                        prefetch.visibility(true, key: item.key, items: items)
                        if let onNearEnd, let index = prefetch.position(of: item.key, in: items),
                            index >= items.count - 6
                        {
                            onNearEnd()
                        }
                    }
                    .onDisappear { prefetch.visibility(false, key: item.key, items: items) }
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            availableWidth = $0
        }
        .modifier(MediaGridPrefetch(prefetch: prefetch, items: items, size: decodeSize))
        .onDisappear { prefetch.reset() }
    }
}

/// The same grid as long as its titles are. Its page draws again as each next page starts and finishes
/// loading, which happens mid-scroll and would otherwise build every poster on screen again. The actions
/// look up what they need when they run, so an earlier one does the same.
extension MediaGrid: @MainActor Equatable {
    static func == (first: MediaGrid, second: MediaGrid) -> Bool {
        first.items == second.items && first.showsDownloadProgress == second.showsDownloadProgress
            && (first.onSelect == nil) == (second.onSelect == nil)
            && (first.onViewDetails == nil) == (second.onViewDetails == nil)
    }
}

/// Reads the prefetch window, so a poster scrolling in or out invalidates only this modifier,
/// not the grid's body and every poster link in it.
private struct MediaGridPrefetch: ViewModifier {
    let prefetch: ArtworkPrefetchState
    let items: [MediaItem]
    let size: ArtworkDecodeSize?

    func body(content: Content) -> some View {
        content.prefetchArtwork(
            size == nil ? [] : prefetch.urls(items), size: size,
            later: size == nil ? [] : prefetch.later(items)
        )
        .preparesTitlePages(prefetch.visibleItems(items))
    }
}

struct CatalogHeading: View {
    let title: String

    var body: some View {
        HStack(spacing: 2) {
            Text(title).foregroundStyle(.primary)
            Image(systemName: "chevron.right").font(.system(size: 17, weight: .bold)).foregroundStyle(.gray)
                .accessibilityHidden(true)
        }.sectionHeading().padding(.vertical, 2).contentShape(Rectangle())
    }
}

func libraryDownload(for item: MediaItem, records: [DownloadRecord]) -> DownloadRecord? {
    // Each poster in the Library runs this, and usually nothing is downloading.
    let unfinished = records.filter { $0.phase != .completed && $0.media.type == item.type }
    guard !unfinished.isEmpty else { return nil }
    let aliases = MediaIdentity.aliases(item)
    let candidates = unfinished.filter { !MediaIdentity.aliases($0.media).isDisjoint(with: aliases) }
    let selected = DownloadTransferPresentation.preferredID(in: candidates, keeping: nil)
    return candidates.first { $0.id == selected }
}

/// The poster's top-left badge: progress while the title downloads (in the Library), then the
/// downloaded arrow. A view of its own, so download progress redraws the badge, not the poster.
private struct PosterDownloadBadge: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    let downloaded: Bool
    let showsProgress: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if showsProgress {
            ZStack {
                if let record = libraryDownload(for: item, records: store.downloads.records) {
                    DownloadProgressBadge(record: record).transition(.opacity)
                } else if downloaded {
                    DownloadedBadge().transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.4), value: downloaded)
        } else if downloaded {
            DownloadedBadge()
        }
    }
}

private struct LibraryPosterAccessibility: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    let watched: Bool
    let downloaded: Bool

    private var status: String? {
        guard let record = libraryDownload(for: item, records: store.downloads.records)
        else {
            return downloaded ? "Downloaded" : nil
        }
        let progress = store.downloads.progress(for: record)
        let presentation = DownloadTransferPresentation(record: record)
        let state = presentation.status(
            networkAvailable: store.downloads.networkAvailable, canTransfer: store.downloads.canTransfer,
            work: progress.work)
        guard
            let fraction = presentation.fraction(progress)
        else { return state }
        return "\(state), \(Int((fraction * 100).rounded(.down))) percent"
    }

    var body: some View {
        Text(item.name).accessibilityLabel(item.name)
            .accessibilityValue(
                [item.releaseInfo ?? item.typeLabel, watched ? "Watched" : nil, status].compactMap { $0 }
                    .joined(separator: ", "))
    }
}
