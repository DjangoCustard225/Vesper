import AVFoundation
import UIKit

/// Keeps Vesper running while it downloads off screen, by playing silence.
///
/// iOS has a way of its own for this (`DownloadBackgroundCoordinator`), but refuses it to an app whose ID a
/// sideloading tool has changed. The silence starts with the first download, as iOS may not let sound
/// start once the app has left the screen, and ends with the last.
@MainActor @Observable final class DownloadKeepAlive {
    static let shared = DownloadKeepAlive()
    private static let key = "downloadsInBackground"
    /// How long to go on without a connection that may be used, before letting iOS suspend Vesper.
    private static let patience = Duration.seconds(10 * 60)

    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: Self.key) } }
    private(set) var isActive = false
    @ObservationIgnored private var silence: SilentPlayback?
    @ObservationIgnored private var givingUp: Task<Void, Never>?

    private init() { isOn = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }

    /// `isNeeded` while anything is downloading, or waiting to, that stops when Vesper does.
    func update(isNeeded: Bool, canTransfer: Bool) {
        guard isOn, isNeeded else {
            stop()
            return
        }
        guard canTransfer else {
            if isActive, givingUp == nil {
                givingUp = Task { [weak self] in
                    try? await Task.sleep(for: Self.patience)
                    if !Task.isCancelled { self?.stop() }
                }
            }
            return
        }
        givingUp?.cancel()
        givingUp = nil
        start()
    }

    /// Back on screen, in case a call or a video ended the silence meanwhile.
    func resume() { silence?.resume() }

    /// A video has closed. Gives the sound back to other apps, and goes on with the silence.
    func videoClosed() {
        // Letting go of the sound off screen could end Vesper's time there.
        if silence == nil || UIApplication.shared.applicationState != .background {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        silence?.restart()
    }

    private func start() {
        guard silence == nil, UIApplication.shared.applicationState != .background else { return }
        let silence = SilentPlayback()
        do { try silence.start() } catch {
            silence.stop()
            return
        }
        self.silence = silence
        isActive = true
    }

    private func stop() {
        givingUp?.cancel()
        givingUp = nil
        guard let silence else { return }
        self.silence = nil
        isActive = false
        // The last file's record and notification still need a moment.
        BackgroundTime.hold("Vesper downloads") { try? await Task.sleep(for: .seconds(3)) }
        silence.stop()
    }
}
