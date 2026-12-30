import SwiftUI
import VesperCore

/// The sections that open from the buttons under the timeline, as in the Apple TV app's player.
enum PlayerSection: String, CaseIterable, Identifiable {
    case info = "Info"
    case episodes = "Episodes"
    case cast = "Cast"
    case related = "Related"
    var id: String { rawValue }
}

struct PlayerSectionButtons: View {
    static let height: CGFloat = 40
    let sections: [PlayerSection]
    let selected: PlayerSection?
    let choose: (PlayerSection) -> Void

    var body: some View {
        // Side by side, or scrolling where a small iPad window is too narrow for them all.
        ViewThatFits(in: .horizontal) {
            buttons
            ScrollView(.horizontal) { buttons }.scrollIndicators(.hidden).scrollClipDisabled()
        }
        .frame(height: Self.height)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            ForEach(sections) { section in
                let isSelected = section == selected
                Button {
                    choose(section)
                } label: {
                    Text(section.rawValue).font(.system(size: 15, weight: .semibold)).fixedSize()
                        .foregroundStyle(isSelected ? .black : .white)
                        .padding(.horizontal, 15).frame(height: Self.height)
                        .background { if isSelected { Capsule().fill(.white) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain).glassEffect(.clear.interactive(), in: .capsule)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityHint(isSelected ? "Closes this section" : "Opens over the video")
            }
        }
    }
}

/// The season of the episode playing, opening on that one.
struct PlayerEpisodesSection: View {
    let title: PlaybackTitle
    let height: CGFloat
    /// The player's side margin. Cards scroll past it to the window's edge.
    let margin: CGFloat
    let play: (Episode) -> Void

    /// What's left for the picture above two lines of text.
    private var pictureHeight: CGFloat { max(60, height - 50) }
    private var pictureWidth: CGFloat { (pictureHeight * 16 / 9).rounded() }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(title.episodes) { episode in
                    card(episode).id(episode.id)
                }
            }.scrollTargetLayout()
        }
        .snapsToCards(margin: margin, stride: pictureWidth + 14)
        .opensOnCard(title.episode?.id)
        .scrollIndicators(.hidden).scrollClipDisabled()
        .padding(.horizontal, -margin)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func card(_ episode: Episode) -> some View {
        let isPlaying = episode.id == title.episode?.id
        let watched = title.watched.contains(episode.id)
        return Button {
            play(episode)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Artwork(url: title.picture(of: episode) ?? title.media.background ?? title.media.poster)
                    .frame(width: pictureWidth, height: pictureHeight)
                    .overlay(alignment: .topTrailing) {
                        if watched, !isPlaying {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                .frame(width: 24, height: 24).background(.black.opacity(0.55), in: .circle)
                                .padding(8)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                .white.opacity(isPlaying ? 0.95 : 0.16), lineWidth: isPlaying ? 2 : 0.5)
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(isPlaying ? "Now Playing" : episode.episode.map { "Episode \($0)" } ?? "Episode")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    Text(episode.displayTitle).font(.system(size: 14, weight: .semibold))
                }
                .lineLimit(1).frame(width: pictureWidth, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(episode.label), \(episode.displayTitle)")
        .accessibilityValue(isPlaying ? "Now playing" : watched ? "Watched" : "Unwatched")
        .accessibilityHint(isPlaying ? "Goes back to the video" : "Plays this episode")
    }
}
