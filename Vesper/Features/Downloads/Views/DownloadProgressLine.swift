import SwiftUI
import VesperCore

/// How far a download is, on its own page: a bar, and one line that says the rest. It redraws by itself as
/// the download moves, leaving the page alone.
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
