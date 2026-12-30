import UIKit
import VesperCore

/// The player's settings menu: speed, audio, subtitles and other players.
@MainActor struct PlayerSettings {
    let controller: AetherPlaybackController
    let players: [VideoPlayer]
    let canFetchSubtitles: Bool
    let hasSubtitleKey: Bool
    let fetchSubtitles: () -> Void
    let openIn: (VideoPlayer) -> Void
    /// Called after a choice, to keep the controls up.
    let changed: () -> Void

    var menu: UIMenu {
        let speed = UIMenu(
            title: "Playback Speed", image: UIImage(systemName: "speedometer"), options: .singleSelection,
            children: PlaybackSpeed.values.map { value in
                choice("\(value.formatted())×", selected: controller.speed == value) {
                    controller.setSpeed(value)
                }
            })
        let audio: UIMenuElement =
            controller.audioTracks.isEmpty
            ? UIAction(title: "Audio", image: UIImage(systemName: "waveform"), attributes: .disabled) { _ in }
            : UIMenu(
                title: "Audio", image: UIImage(systemName: "waveform"), options: .singleSelection,
                children: controller.audioTracks.map { track in
                    choice(track.name, selected: controller.selectedAudio == track.id) {
                        Haptics.play(.selection)
                        controller.selectAudio(track.id)
                    }
                })
        let subtitles = UIMenu(
            title: "Subtitles", image: UIImage(systemName: "captions.bubble"), options: .singleSelection,
            children: [
                choice("Off", selected: controller.selectedSubtitle == -1) {
                    Haptics.play(.selection)
                    controller.selectSubtitle(-1)
                }
            ]
                + controller.subtitleTracks.map { track in
                    choice(track.name, selected: controller.selectedSubtitle == track.id) {
                        Haptics.play(.selection)
                        controller.selectSubtitle(track.id)
                    }
                })
        let onlineSubtitles = UIAction(
            title: "Fetch Subtitles", subtitle: hasSubtitleKey ? nil : "Add a SubDL key in Settings",
            image: UIImage(systemName: "magnifyingglass"),
            attributes: canFetchSubtitles && hasSubtitleKey ? [] : .disabled
        ) { _ in fetchSubtitles() }
        let otherPlayers = UIMenu(
            options: .displayInline,
            children: players.filter { $0 != .aether }.map { player in
                UIAction(
                    title: "Open in \(player.title)", image: UIImage(systemName: "arrow.up.right.square")
                ) { _ in openIn(player) }
            })
        return UIMenu(children: [
            speed, audio,
            UIMenu(
                title: "Subtitles", image: UIImage(systemName: "captions.bubble"),
                children: subtitles.children + [onlineSubtitles]), otherPlayers,
        ])
    }

    private func choice(
        _ title: String, selected: Bool, action: @escaping () -> Void
    ) -> UIAction {
        UIAction(
            title: title, state: selected ? .on : .off
        ) { _ in
            action()
            changed()
        }
    }
}
