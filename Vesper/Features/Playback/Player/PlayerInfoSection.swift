import SwiftUI
import VesperCore

/// What is playing: its picture, name, facts and description, how long is left, and ways to start over or
/// see its page.
struct PlayerInfoSection: View {
    let controller: AetherPlaybackController
    /// Shown until the details arrive.
    let name: String
    let title: PlaybackTitle?
    let isNarrow: Bool
    let height: CGFloat
    let startOver: () -> Void
    let showTitle: () -> Void
    let showDescription: () -> Void

    private var isSeries: Bool { title?.media.type == "series" }
    private var canStartOver: Bool { controller.isSeekable || controller.hasEnded }

    var body: some View {
        Group {
            if isNarrow {
                VStack(alignment: .leading, spacing: 12) {
                    text
                    Spacer(minLength: 0)
                    HStack(spacing: 8) { buttons }
                }
            } else {
                HStack(alignment: .top, spacing: 20) {
                    picture
                    text.frame(maxWidth: 560, alignment: .leading)
                    Spacer(minLength: 0)
                    VStack(spacing: 10) { buttons }.frame(width: 156)
                }
            }
        }
        // The player's text keeps its size over the video, as the system player's does.
        .dynamicTypeSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let size = CGSize(width: (height * 0.76 * 16 / 9).rounded(), height: (height * 0.76).rounded())
        return Artwork(url: title?.picture)
            .frame(width: size.width, height: size.height).clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
            .accessibilityHidden(true)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                // An episode goes by its own name, under the show's.
                if title?.episode != nil {
                    Text(title?.media.name ?? name).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Text(title?.episode?.displayTitle ?? title?.media.name ?? name)
                    .font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if let facts = title?.facts, !facts.isEmpty {
                    Text(facts).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .lineLimit(1).accessibilityElement(children: .combine)
            if let description = title?.description {
                TitleDescription(text: description, lines: height > 200 ? 5 : 3, action: showDescription)
            }
            PlayerTimeLeft(controller: controller)
        }
    }

    @ViewBuilder private var buttons: some View {
        button("Start Over", symbol: "arrow.counterclockwise", action: startOver)
            .disabled(!canStartOver).opacity(canStartOver ? 1 : 0.35)
        button(isSeries ? "Go to Show" : "Go to Movie", symbol: "info.circle", action: showTitle)
    }

    private func button(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 15, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 12)
                .frame(maxWidth: .infinity).frame(height: 44).contentShape(.capsule)
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// "23 min left · Ends at 22:45". A view of its own, as it follows the clock.
private struct PlayerTimeLeft: View {
    let controller: AetherPlaybackController

    private var text: String? {
        let timeline = controller.timeline
        guard timeline.isSeekable, timeline.duration > 0, !controller.hasEnded else { return nil }
        let seconds = max(0, timeline.duration - timeline.elapsed) / Double(controller.speed)
        let left = PlaybackTitle.length(max(1, Int((seconds / 60).rounded()))) + " left"
        // Paused, it ends later with every minute that goes by.
        guard controller.isPlaying else { return left }
        let end = Date.now.addingTimeInterval(seconds)
        return left + " · Ends at " + end.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        if let text {
            Text(text).font(.system(size: 13, weight: .medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
        }
    }
}
