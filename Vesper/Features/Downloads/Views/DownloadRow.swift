import SwiftUI
import VesperCore

/// A download in a list, as in Apple's TV app: its picture, name and a line about it, then what `trailing`
/// adds. While choosing what to remove, a circle in front takes the place of everything a tap would do.
struct DownloadRow<Trailing: View>: View {
    let record: DownloadRecord
    let picture: DownloadPicture.Kind
    let title: String
    let subtitle: String
    /// The downloads this row stands for.
    let ids: Set<UUID>
    @Binding var selection: DownloadSelection
    /// What tapping the row does, if anything.
    var open: (() -> Void)? = nil
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 0) {
            Button(action: tapped) { details.contentShape(Rectangle()) }
                .buttonStyle(.menuCard).allowsHitTesting(selection.isOn || open != nil)
                .accessibilityAddTraits(selection.isOn && selection.contains(ids) ? .isSelected : [])
            if !selection.isOn { trailing }
        }
        // As in the TV app, names beside pictures only grow at the accessibility text sizes.
        .dynamicTypeSize(textSize.isAccessibilitySize ? textSize : min(textSize, .large))
    }

    private var details: some View {
        HStack(spacing: picture == .poster ? 13 : 15) {
            if selection.isOn { DownloadCheckmark(isOn: selection.contains(ids)) }
            DownloadPicture(record: record, kind: picture)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.callout).foregroundStyle(.primary).lineLimit(2)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tapped() {
        if selection.isOn { selection.toggle(ids) } else { open?() }
    }
}

private struct DownloadCheckmark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title2)
            .symbolRenderingMode(.palette)
            .foregroundStyle(isOn ? .black : .gray, .white)
            .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
    }
}

/// A download's poster, or an episode's still.
struct DownloadPicture: View {
    enum Kind { case poster, still }

    @Environment(AppStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    let record: DownloadRecord
    var kind = Kind.poster
    var height: CGFloat = 70

    private var size: CGSize {
        CGSize(width: (kind == .poster ? height * 2 / 3 : height * 16 / 9).rounded(), height: height)
    }

    private var artwork: String? {
        guard kind == .still else { return record.media.poster }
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
