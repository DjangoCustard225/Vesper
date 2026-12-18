import SwiftUI
import VesperCore

struct SourceResultCard: View {
    let option: StreamOption
    let action: () -> Void
    var isDownloadMode = false
    var isInDownloads = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var lines: [String] {
        (option.source.description ?? option.source.title ?? "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var title: String { option.displayName }

    private var summary: String {
        var parts = [
            option.source.label.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(
                separator: " · ")
        ]
        if let size = option.nzbRelease?.size ?? option.source.behaviorHints?.videoSize, size > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var transport: String {
        if option.source.nzbUrl != nil { return "Usenet" }
        if option.source.infoHash != nil { return "Torrent" }
        if option.source.externalUrl != nil || option.source.ytId != nil { return "External" }
        return "Stream"
    }

    private var extraDetails: String {
        (lines.first == title ? Array(lines.dropFirst()) : lines).joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline.weight(.semibold)).foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                if !summary.isEmpty && summary != title {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
                if !extraDetails.isEmpty {
                    Text(extraDetails).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
                if let posted = option.nzbRelease?.posted {
                    Text(posted, format: .relative(presentation: .named)).font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(transport).foregroundStyle(.white)
                    Text("·")
                    Text(option.addonName).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }.font(.subheadline).foregroundStyle(.secondary)
                if isDownloadMode && isInDownloads {
                    Label("In Downloads", systemImage: "arrow.down.circle.fill").font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .modifier(SourceCardSurface())
        }.buttonStyle(.plain)
            .accessibilityLabel(
                [title, option.source.label, option.source.detail, option.addonName].joined(separator: ", ")
            )
            .accessibilityValue(isInDownloads ? "In Downloads" : "")
            .accessibilityHint(
                isDownloadMode
                    ? "Downloads this source. Long press for its full name."
                    : "Plays this source. Long press for its full name and more options.")
    }
}
