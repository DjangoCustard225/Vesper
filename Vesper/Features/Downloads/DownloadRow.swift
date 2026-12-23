import SwiftUI
import VesperCore

/// How far a download is: a bar, and one line that says the rest. It redraws by itself as the download
/// moves, leaving the row and its picture alone.
struct DownloadProgressLine: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let record: DownloadRecord
    var height: CGFloat = 4

    private var presentation: DownloadTransferPresentation { .init(record: record) }
    private var stopped: Bool { [.paused, .pausing, .failed].contains(record.phase) }

    var body: some View {
        let progress = store.downloads.progress(for: record)
        VStack(alignment: .leading, spacing: height + 3) {
            if record.phase != .completed {
                let fraction = presentation.fraction(progress) ?? 0
                CapsuleProgress(value: fraction, height: height).opacity(stopped ? 0.5 : 1)
                    .animation(reduceMotion ? nil : .linear(duration: 0.4), value: fraction)
                    .accessibilityElement().accessibilityLabel("Download progress")
                    .accessibilityValue("\(Int((fraction * 100).rounded(.down))) percent")
            }
            if let message = presentation.supportingMessage {
                Label(
                    message,
                    systemImage: record.phase == .failed ? "exclamationmark.circle.fill" : "info.circle"
                )
                .foregroundStyle(record.phase == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                // Checked each second, as a speed goes stale when nothing more arrives.
                TimelineView(.animation(minimumInterval: 1, paused: record.phase != .downloading)) { _ in
                    Text(
                        presentation.summary(
                            progress, networkAvailable: store.downloads.networkAvailable,
                            canTransfer: store.downloads.canTransfer)
                    )
                    .foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
                }
            }
        }
        .font(.footnote)
    }
}

/// One download in a list: its picture, name, progress and the one thing to do with it now.
struct DownloadRow: View {
    enum Picture { case poster, still }

    @Environment(\.dynamicTypeSize) private var dynamicType
    let record: DownloadRecord
    let picture: Picture
    let title: String
    let subtitle: String?
    /// What tapping the row does, if anything.
    var open: (() -> Void)? = nil
    let play: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if let open {
                Button(action: open) { details.contentShape(Rectangle()) }.buttonStyle(.plain)
            } else {
                details
            }
            DownloadTransferAction(record: record, play: play)
        }
        .padding(.vertical, 4)
    }

    private var details: some View {
        HStack(spacing: 14) {
            if !dynamicType.isAccessibilitySize { DownloadPicture(record: record, picture: picture) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
                if let subtitle, subtitle != title {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
                }
                DownloadProgressLine(record: record).padding(.top, 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A download's poster, or an episode's still.
struct DownloadPicture: View {
    @Environment(AppStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    let record: DownloadRecord
    var picture = DownloadRow.Picture.poster
    /// The height of a poster. Stills keep their own size.
    var height: CGFloat = 72

    private var size: CGSize {
        picture == .poster ? CGSize(width: height * 2 / 3, height: height) : CGSize(width: 104, height: 58.5)
    }

    private var artwork: String? {
        guard picture == .still else { return record.media.poster }
        return record.episode?.thumbnail ?? record.detailArtwork?.backdropURL ?? record.media.background
            ?? record.media.poster
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Artwork(
            url: DownloadArtwork.url(artwork, record: record, downloads: store.downloads),
            decodeSize: ArtworkDecodeSize(width: size.width, height: size.height, scale: displayScale)
        )
        .frame(width: size.width, height: size.height).clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}
