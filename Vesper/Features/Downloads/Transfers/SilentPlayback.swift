import AVFoundation

/// Plays silence on a loop. iOS doesn't suspend an app that is playing sound, and this mixes with whatever
/// else is playing instead of stopping it.
@MainActor final class SilentPlayback {
    private var player: AVAudioPlayer?
    private var watcher: AudioSessionWatcher?

    func start() throws {
        try play()
        watcher = AudioSessionWatcher { [weak self] change in
            switch change {
            case .lost: break
            // A call or Siri stops the silence too, so it goes on once they are done.
            case .interruptionEnded, .outputRemoved, .routeChanged: self?.resume()
            }
        }
    }

    /// Plays again if something stopped it.
    func resume() { if player?.isPlaying != true { restart() } }

    /// Plays again with settings of its own, after a video has used the sound.
    func restart() {
        player?.stop()
        try? play()
    }

    func stop() {
        watcher = nil
        player?.stop()
        player = nil
        guard !PlaybackAudioOwnership.isActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func play() throws {
        // A video that is playing has the sound set up its own way, which does for silence as well.
        if !PlaybackAudioOwnership.isActive {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
            try session.setActive(true)
        }
        let player = try AVAudioPlayer(data: Self.silence, fileTypeHint: AVFileType.wav.rawValue)
        player.numberOfLoops = -1
        guard player.play() else { throw CocoaError(.featureUnsupported) }
        self.player = player
    }

    /// One second of silence as a WAV file: 16-bit, one channel.
    private static let silence: Data = {
        let rate: UInt32 = 8_000, size = rate * 2
        func bytes(_ value: some FixedWidthInteger) -> Data {
            withUnsafeBytes(of: value.littleEndian) { Data($0) }
        }
        var file = Data("RIFF".utf8) + bytes(36 + size) + Data("WAVEfmt ".utf8)
        file += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1))
        file += bytes(rate) + bytes(size) + bytes(UInt16(2)) + bytes(UInt16(16))
        file += Data("data".utf8) + bytes(size) + Data(count: Int(size))
        return file
    }()
}
