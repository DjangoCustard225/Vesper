import SwiftUI
import VesperCore

struct PosterCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    let item: MediaItem
    var width: CGFloat? = nil
    var showsDownloadProgress = false

    private var watched: Bool { WatchProgress.supports(item) && store.isWatched(item) }
    private var downloaded: Bool { store.downloads.hasCompletedTitle(item) }

    var body: some View {
        Color.clear.aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    Artwork(
                        url: item.poster,
                        decodeSize: ArtworkDecodeSize(
                            width: geometry.size.width, height: geometry.size.height, scale: displayScale),
                        fallback: ArtworkFallback.poster(for: item))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Design.posterCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Design.posterCornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .overlay(alignment: .topTrailing) {
                if watched { WatchedBadge().padding(8) }
            }
            .overlay(alignment: .topLeading) {
                PosterDownloadBadge(item: item, downloaded: downloaded, showsProgress: showsDownloadProgress)
                    .padding(8)
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(.interaction, Rectangle())
            .accessibilityRepresentation {
                LibraryPosterAccessibility(
                    item: item, watched: watched, downloaded: downloaded,
                    showsDownloadProgress: showsDownloadProgress)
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
    /// Where an `onSelect` caller's own navigation zooms from. Links the grid makes itself use its own.
    var zoomNamespace: Namespace.ID? = nil
    @State private var prefetch = ArtworkPrefetchState()
    @Environment(\.displayScale) private var displayScale
    @State private var availableWidth: CGFloat = 0
    @Environment(\.posterWidth) private var posterWidth
    @Namespace private var zoom

    private var decodeSize: ArtworkDecodeSize? {
        guard availableWidth > 0 else { return nil }
        let count = max(
            1, floor((availableWidth + Design.posterSpacing) / (posterWidth + Design.posterSpacing)))
        let width = min(posterWidth * 1.4, (availableWidth - Design.posterSpacing * (count - 1)) / count)
        return ArtworkDecodeSize(width: width, height: width * 1.5, scale: displayScale)
    }

    var body: some View {
        LazyVGrid(columns: Design.columns(posterWidth: posterWidth), alignment: .leading, spacing: 16) {
            ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                Group {
                    if let onSelect {
                        Button {
                            onSelect(item)
                        } label: {
                            if let zoomNamespace {
                                PosterCard(item: item, showsDownloadProgress: showsDownloadProgress)
                                    .zoomSource(item.key, in: zoomNamespace)
                            } else {
                                PosterCard(item: item, showsDownloadProgress: showsDownloadProgress)
                            }
                        }
                    } else {
                        NavigationLink {
                            DetailView(item: item).zoomTransition(from: item.key, in: zoom)
                        } label: {
                            PosterCard(item: item, showsDownloadProgress: showsDownloadProgress)
                                .zoomSource(item.key, in: zoom)
                        }
                    }
                }.buttonStyle(.plain).hoverEffect(.lift)
                    .modifier(MediaContextMenu(item: item, onViewDetails: onViewDetails))
                    .id(item.key)
                    .onScrollVisibilityChange(threshold: 0.01) { visible in
                        prefetch.visibility(visible, key: item.key, items: items)
                    }
                    .onAppear { if index >= items.count - 6 { onNearEnd?() } }
            }
        }
        .scrollTargetLayout()
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            availableWidth = $0
        }
        .modifier(MediaGridPrefetch(prefetch: prefetch, items: items, size: decodeSize))
        .onDisappear { prefetch.reset() }
    }
}

/// Reads the prefetch window, so a poster scrolling in or out invalidates only this modifier,
/// not the grid's body and every poster link in it.
private struct MediaGridPrefetch: ViewModifier {
    let prefetch: ArtworkPrefetchState
    let items: [MediaItem]
    let size: ArtworkDecodeSize?

    func body(content: Content) -> some View {
        content.prefetchArtwork(size == nil ? [] : prefetch.urls(items), size: size)
            .preparesTitlePages(prefetch.visibleItems(items))
    }
}

struct CatalogHeading: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.title2.bold()).foregroundStyle(.primary)
            Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.gray)
                .accessibilityHidden(true)
        }.padding(.vertical, 2).contentShape(Rectangle())
    }
}

func libraryDownload(for item: MediaItem, records: [DownloadRecord]) -> DownloadRecord? {
    // Each poster in the Library runs this, so the title's identity is worked out once.
    let aliases = MediaIdentity.aliases(item)
    let candidates = records.filter {
        $0.phase != .completed && $0.media.type == item.type
            && !MediaIdentity.aliases($0.media).isDisjoint(with: aliases)
    }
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

    var body: some View {
        if showsProgress, let record = libraryDownload(for: item, records: store.downloads.records) {
            DownloadProgressBadge(record: record)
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
    let showsDownloadProgress: Bool

    private var status: String? {
        guard showsDownloadProgress, let record = libraryDownload(for: item, records: store.downloads.records)
        else {
            return downloaded ? "Downloaded" : nil
        }
        let progress = store.downloads.progress(for: record)
        let presentation = DownloadTransferPresentation(record: record)
        let state = presentation.status(
            networkAvailable: store.downloads.networkAvailable, canTransfer: store.downloads.canTransfer,
            work: progress.work)
        guard
            let fraction = presentation.fraction(
                bytes: progress.bytes, total: progress.total, work: progress.work)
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
