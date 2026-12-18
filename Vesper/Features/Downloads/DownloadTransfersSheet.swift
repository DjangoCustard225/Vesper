import SwiftUI
import VesperCore

struct DownloadTransferRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicType
    let record: DownloadRecord
    var open: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    if !dynamicType.isAccessibilitySize {
                        Artwork(
                            url: store.downloads.localArtwork(record.media.poster, record: record)?
                                .absoluteString ?? record.media.poster
                        )
                        .frame(width: 40, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                        }
                        .accessibilityHidden(true)
                    }
                    DownloadTransferSummary(
                        record: record, title: record.media.name, subtitle: record.subtitle)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Opens download details")
            DownloadTransferAction(record: record)
        }.padding(.vertical, 6)
    }
}

struct DownloadTransferSummary: View {
    @Environment(AppStore.self) private var store
    let record: DownloadRecord
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            if let subtitle, subtitle != title {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            DownloadTransferProgress(record: record, compact: true)
            if let message = DownloadTransferPresentation(record: record).supportingMessage {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Only the active transfer's speed and ETA tick. Artwork and the surrounding list remain static.
struct DownloadTransferProgress: View {
    @Environment(AppStore.self) private var store
    let record: DownloadRecord
    var compact = false
    private var progress: DownloadProgress { store.downloads.progress(for: record) }
    private var presentation: DownloadTransferPresentation { .init(record: record) }
    private var fraction: Double? {
        presentation.fraction(bytes: progress.bytes, total: progress.total, work: progress.work)
    }
    private var running: Bool {
        record.phase == .downloading && progress.work == nil && record.message == nil
    }
    private var size: String? {
        let bytes = record.phase == .completed ? record.receivedBytes : progress.bytes
        let total = record.phase == .completed ? record.receivedBytes : progress.total
        guard bytes > 0 || total != nil else { return nil }
        let written = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return total.map {
            written + " of " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        } ?? written
    }
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(
                    presentation.status(
                        networkAvailable: store.downloads.networkAvailable,
                        canTransfer: store.downloads.canTransfer, work: progress.work))
                Spacer(minLength: 8)
                if let fraction, record.phase != .completed {
                    Text(
                        Double(Int((fraction * 100).rounded(.down))) / 100,
                        format: .percent.precision(.fractionLength(0))
                    ).monospacedDigit()
                } else if record.phase == .completed {
                    Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                }
            }.font(compact ? .caption : .subheadline).foregroundStyle(.secondary)
            if record.phase != .completed {
                if let fraction {
                    // The same bar as Continue Watching.
                    CapsuleProgress(value: fraction, height: compact ? 4 : 6)
                        .accessibilityElement().accessibilityLabel("Download progress")
                        .accessibilityValue("\(Int((fraction * 100).rounded(.down))) percent")
                } else if record.phase == .preparing || record.phase == .downloading {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("Preparing download")
                }
            }
            if let size {
                Text(size).font(compact ? .caption2 : .caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if running {
                DownloadTransferRate(progress: progress, compact: compact)
            }
        }
    }
}

private struct DownloadTransferRate: View {
    let progress: DownloadProgress
    let compact: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if progress.currentSpeed > 0 {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(speed)
                        Spacer(minLength: 8)
                        if let remaining { Text(remaining) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(speed)
                        if let remaining { Text(remaining) }
                    }
                }.font(compact ? .caption2 : .caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
    private var speed: String {
        ByteCountFormatter.string(
            fromByteCount: Int64(min(progress.currentSpeed, Double(Int64.max / 2))), countStyle: .file) + "/s"
    }
    private var remaining: String? {
        guard let seconds = progress.remaining, seconds.isFinite else { return nil }
        return seconds < 60
            ? "Less than a minute remaining" : "\(Int(min(seconds / 60, 99999))) min remaining"
    }
}

struct DownloadTransferAction: View {
    @Environment(AppStore.self) private var store
    let record: DownloadRecord
    var prominent = false
    /// An icon in a glass circle, for a download card.
    var circular = false
    var play: (() -> Void)? = nil
    @State private var choosingFile = false
    @State private var enteringPassword = false
    @State private var password = ""
    private var action: DownloadTransferPresentation.Action {
        DownloadTransferPresentation(record: record).action
    }
    private var label: some View {
        Label(record.phase == .pausing ? "Pausing…" : action.title, systemImage: action.symbol)
    }
    var body: some View {
        Group {
            if prominent {
                Button(action: perform) { label.frame(maxWidth: .infinity, minHeight: 24) }
                    .buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .foregroundStyle(.black)
            } else if circular {
                // A card's own action: play stands out in white, the rest are glass.
                if action == .play {
                    Button(action: perform) { label.labelStyle(.iconOnly).frame(width: 24, height: 24) }
                        .buttonStyle(.glassProminent).buttonBorderShape(.circle).controlSize(.large)
                        .foregroundStyle(.black)
                } else {
                    Button(action: perform) { label.labelStyle(.iconOnly).frame(width: 24, height: 24) }
                        .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                }
            } else {
                Button(action: perform) { label.frame(minHeight: Design.minimumHitTarget) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).tint(.primary)
                    .frame(minWidth: Design.minimumHitTarget, minHeight: Design.minimumHitTarget)
            }
        }
        .disabled(record.phase == .pausing || (action == .play && play == nil))
        .accessibilityLabel(action.title + " download")
        .sheet(isPresented: $choosingFile) {
            // Laid out like the source picker: the release's videos as cards.
            NavigationStack {
                SourceResultsScrollView {
                    Text("This release has more than one video. Choose the one to download.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                    ForEach(record.usenetFiles ?? [], id: \.self) { name in
                        Button {
                            store.downloads.selectUsenetFile(record.id, name: name); choosingFile = false
                        } label: {
                            Text(name).font(.headline.weight(.semibold)).foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .modifier(SourceCardSurface())
                        }
                        .buttonStyle(.plain).accessibilityHint("Downloads this video")
                    }
                }
                .navigationTitle("Choose Video").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { choosingFile = false } }
                }
            }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .alert("Archive Password", isPresented: $enteringPassword) {
            SecureField("Password", text: $password)
            Button("Cancel", role: .cancel) { password = "" }
            Button("Continue") {
                store.downloads.setArchivePassword(record.id, password: password); password = ""
            }.disabled(password.isEmpty)
        }
    }
    private func perform() {
        switch action {
        case .pause:
            Haptics.play(.light)
            store.downloads.requestPause(record.id)
        case .resume, .retry:
            Haptics.play(.light)
            store.downloads.requestResume(record.id)
        case .play: play?()
        case .chooseVideo: choosingFile = true
        case .enterPassword: enteringPassword = true
        }
    }
}

/// A download's progress as a ring, with a pause or warning mark once it has stopped. The title
/// page's download button and Library posters share it.
struct DownloadRing: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let record: DownloadRecord
    var diameter: CGFloat = 22
    var lineWidth: CGFloat = 2.5

    private var paused: Bool { record.phase == .paused || record.phase == .pausing }

    var body: some View {
        let progress = store.downloads.progress(for: record)
        let fraction = DownloadTransferPresentation(record: record).fraction(
            bytes: progress.bytes, total: progress.total, work: progress.work)
        ZStack {
            Circle().stroke(.primary.opacity(0.25), lineWidth: lineWidth)
            if let fraction {
                Circle().trim(from: 0, to: max(0.02, fraction))
                    .stroke(.primary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.4), value: fraction)
            }
            if record.phase == .failed {
                Image(systemName: "exclamationmark").font(.system(size: diameter * 0.41, weight: .bold))
            } else if paused {
                Image(systemName: "pause.fill").font(.system(size: diameter * 0.36, weight: .bold))
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityValue(status(fraction))
    }

    private func status(_ fraction: Double?) -> String {
        if record.phase == .failed { return "Download failed" }
        if paused { return "Paused" }
        return fraction.map { "Downloading, \(Int(($0 * 100).rounded(.down))) percent" } ?? "Downloading"
    }
}

/// A Library poster's corner badge while its title downloads: the same circle as the downloaded and
/// watched badges, holding the progress ring. Posters stay fully visible.
struct DownloadProgressBadge: View {
    let record: DownloadRecord

    var body: some View {
        DownloadRing(record: record, diameter: 17, lineWidth: 2)
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(.ultraThinMaterial, in: Circle())
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
