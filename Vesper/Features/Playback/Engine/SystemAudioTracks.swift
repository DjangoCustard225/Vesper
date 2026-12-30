import AVFoundation

/// The audio languages of a stream the system plays by itself, which the engine can't list or choose.
@MainActor final class SystemAudioTracks {
    private(set) var tracks: [PlaybackTrack] = []
    private var item: AVPlayerItem?
    private var group: AVMediaSelectionGroup?
    private var options: [Int32: AVMediaSelectionOption] = [:]
    private var loading: Task<Void, Never>?

    /// The one playing, or -1.
    var selected: Int32 {
        guard let item, let group,
            let option = item.currentMediaSelection.selectedMediaOption(in: group)
        else { return -1 }
        return options.first { $0.value == option }?.key ?? -1
    }

    /// Finds an item's languages, once, and selects the one picked before, or else set in Settings. Calls
    /// `found` when done.
    func follow(
        _ item: AVPlayerItem, picked: PlaybackPicks.Track?, found: @escaping @MainActor () -> Void
    ) {
        guard item !== self.item else { return }
        reset()
        self.item = item
        loading = Task { [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
                !Task.isCancelled, let self, self.item === item
            else { return }
            self.group = group
            for (index, option) in group.options.enumerated() {
                let id = Int32(index)
                self.options[id] = option
                self.tracks.append(PlaybackTrack(id: id, name: option.displayName))
            }
            let same = group.options.first {
                picked?.isSame(name: $0.displayName, language: $0.extendedLanguageTag) == true
            }
            let languages = [picked?.preference, PlaybackLanguagePreferences.audio].compactMap { $0 }
            let preferred =
                same
                ?? AVMediaSelectionGroup.mediaSelectionOptions(
                    from: group.options, filteredAndSortedAccordingToPreferredLanguages: languages
                ).first
            if let preferred, !languages.isEmpty { item.select(preferred, in: group) }
            found()
        }
    }

    /// False when there is no such language.
    func select(_ id: Int32) -> Bool {
        guard let item, let group, let option = options[id] else { return false }
        item.select(option, in: group)
        return true
    }

    func pick(_ id: Int32) -> PlaybackPicks.Track? {
        options[id].map { PlaybackPicks.Track(language: $0.extendedLanguageTag, name: $0.displayName) }
    }

    func reset() {
        loading?.cancel()
        loading = nil
        item = nil
        group = nil
        options = [:]
        tracks = []
    }

    isolated deinit { loading?.cancel() }
}
