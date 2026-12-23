import AVFAudio
import MediaPlayer
import SwiftUI
import UIKit

enum PlayerSwipeSide { case brightness, volume }

@MainActor @Observable final class PlayerSystemAdjustments {
    /// What is being changed, for its on-screen level. Stays a moment after the change.
    private(set) var showing: PlayerSwipeSide?
    /// From 0 to 1, as is the volume.
    private(set) var brightness: CGFloat = 0
    private(set) var volume = CGFloat(AVAudioSession.sharedInstance().outputVolume)
    /// While a finger sets the volume, the system's own reports of it lag behind and are ignored.
    @ObservationIgnored private var settingVolume = false
    @ObservationIgnored private var volumeObservation: NSKeyValueObservation?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored let volumeView: MPVolumeView = {
        let view = MPVolumeView()
        view.showsVolumeSlider = true
        return view
    }()

    @ObservationIgnored private weak var brightnessScreen: UIScreen?
    @ObservationIgnored private var previousBrightness: CGFloat?
    @ObservationIgnored private var lastGestureBrightness: CGFloat?
    @ObservationIgnored private var gestureStart: CGFloat = 0
    /// The last volume that could be heard, for the mute button to return to.
    @ObservationIgnored private var audibleVolume: CGFloat = 0.25
    /// Whether the last adjustment sat at 0% or 100%, so reaching a limit plays one haptic.
    @ObservationIgnored private var atLimit = false

    func begin(_ side: PlayerSwipeSide) {
        defer { atLimit = gestureStart <= 0 || gestureStart >= 1 }
        switch side {
        case .brightness:
            guard let screen = volumeView.window?.windowScene?.screen else { return }
            brightnessScreen = screen
            let current = screen.brightness
            if previousBrightness == nil { previousBrightness = current }
            gestureStart = current
        case .volume:
            volumeView.layoutIfNeeded()
            gestureStart =
                volumeSlider().map { CGFloat($0.value) }
                ?? CGFloat(AVAudioSession.sharedInstance().outputVolume)
            if gestureStart > 0 { audibleVolume = gestureStart }
        }
        hideTask?.cancel()
        settingVolume = side == .volume
        show(gestureStart, for: side)
    }

    /// Turns the sound off, or back to what it was. From silence with nothing to go back to, to a quiet
    /// level.
    func toggleMute() {
        begin(.volume)
        if gestureStart <= 0 { Haptics.play(.light) }
        adjust(.volume, fraction: gestureStart > 0 ? -gestureStart : audibleVolume)
        end()
    }

    /// Keeps the level right when the volume buttons or another app change it.
    func observeVolume() {
        guard volumeObservation == nil else { return }
        volume = CGFloat(AVAudioSession.sharedInstance().outputVolume)
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume) {
            @Sendable [weak self] session, _ in
            let value = CGFloat(session.outputVolume)
            Task { @MainActor in self?.volumeChanged(to: value) }
        }
    }

    private func volumeChanged(to value: CGFloat) {
        guard !settingVolume, abs(value - volume) > 0.001 else { return }
        show(value, for: .volume)
        end()
    }

    private func show(_ level: CGFloat, for side: PlayerSwipeSide) {
        switch side {
        case .brightness: brightness = level
        case .volume: volume = level
        }
        if showing != side { showing = side }
    }

    func end() {
        settingVolume = false
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            self?.showing = nil
        }
    }

    /// Puts the level away at once.
    func dismiss() {
        settingVolume = false
        hideTask?.cancel()
        showing = nil
    }

    func adjust(_ side: PlayerSwipeSide, fraction: CGFloat) {
        let value = min(1, max(0, gestureStart + fraction))
        let limit = value == 0 || value == 1
        if limit, !atLimit { Haptics.play(.limit) }
        atLimit = limit
        switch side {
        case .brightness:
            guard let brightnessScreen else { return }
            brightnessScreen.brightness = value
            lastGestureBrightness = value
        case .volume:
            guard let slider = volumeSlider() else { return }
            slider.setValue(Float(value), animated: false)
            slider.sendActions(for: .valueChanged)
        }
        show(value, for: side)
    }

    func restoreBrightness() {
        defer {
            previousBrightness = nil
            lastGestureBrightness = nil
        }
        guard let brightnessScreen, let previousBrightness, let lastGestureBrightness,
            abs(brightnessScreen.brightness - lastGestureBrightness) < 0.01
        else { return }
        brightnessScreen.brightness = previousBrightness
    }

    private func volumeSlider() -> UISlider? {
        func find(in view: UIView) -> UISlider? {
            if let slider = view as? UISlider { return slider }
            for subview in view.subviews {
                if let slider = find(in: subview) { return slider }
            }
            return nil
        }
        return find(in: volumeView)
    }
}

struct SystemVolumeAttachment: UIViewRepresentable {
    let adjustments: PlayerSystemAdjustments

    func makeUIView(context: Context) -> MPVolumeView { adjustments.volumeView }

    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
