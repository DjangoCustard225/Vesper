import SwiftUI
import UsenetEngine
import VesperCore

@MainActor @Observable final class UsenetPlaybackCoordinator {
    var request: PlaybackRequest?
    var choices: [UsenetVideo] = []
    var error: String?
    private(set) var stage = UsenetPreparationStage.preparing
    private(set) var preparing = false
    private(set) var readingFile = false
    private(set) var importedName: String?
    private var token: UUID?
    private var selected: UsenetVideo?
    private var episodeTarget: UsenetEpisodeTarget?
    private var makeRequest: ((URL, UsenetVideo) -> PlaybackRequest)?
    private var operation: Task<Void, Never>?
    /// What the open video was prepared from, so it can be prepared again if it fails.
    private var input: (source: StreamSource?, data: Data?, passwords: [String])?

    func prepare(
        source: StreamSource? = nil, data: Data? = nil, episodeTarget: UsenetEpisodeTarget? = nil,
        makeRequest: @escaping (URL, UsenetVideo) -> PlaybackRequest
    ) async {
        guard request == nil else { return }
        let token = begin(makeRequest: makeRequest)
        importedName = nil
        self.episodeTarget = episodeTarget
        await loadVideos(token: token, source: source, data: data)
    }

    /// Selection starts an owned import immediately. Sheet dismissal never controls whether work runs.
    func importFile(_ url: URL, makeRequest: @escaping (URL, UsenetVideo) -> PlaybackRequest) {
        guard request == nil else { return }
        let token = begin(makeRequest: makeRequest)
        importedName = url.lastPathComponent
        readingFile = true
        stage = .readingNZB
        operation = Task {
            do {
                let data = try await Task.detached { try UsenetService.importFile(url) }.value
                try Task.checkCancellation()
                guard self.token == token else { return }
                readingFile = false
                await loadVideos(token: token, data: data)
            } catch {
                await failed(error, token: token, fallback: "The NZB file could not be opened.")
            }
        }
    }

    func prepareNZB(
        name: String, episodeTarget: UsenetEpisodeTarget? = nil,
        fetch: @escaping @MainActor () async throws -> NZBDownload,
        makeRequest: @escaping (URL, UsenetVideo) -> PlaybackRequest
    ) async {
        guard request == nil else { return }
        let token = begin(makeRequest: makeRequest)
        importedName = name
        self.episodeTarget = episodeTarget
        stage = .fetchingNZB
        do {
            let download = try await fetch()
            try Task.checkCancellation()
            guard self.token == token else { return }
            await loadVideos(
                token: token, data: download.data, passwords: download.password.map { [$0] } ?? [])
        } catch {
            await failed(error, token: token, fallback: "The NZB could not be retrieved.")
        }
    }

    private func begin(makeRequest: @escaping (URL, UsenetVideo) -> PlaybackRequest) -> UUID {
        cancel()
        let token = UUID()
        stage = .preparing
        self.token = token
        self.makeRequest = makeRequest
        preparing = true
        error = nil
        return token
    }

    private func loadVideos(
        token: UUID, source: StreamSource? = nil, data: Data? = nil, passwords: [String] = []
    ) async {
        input = (source, data, passwords)
        do {
            let catalog = try await catalog(token: token)
            let matched = episodeTarget.map { target in catalog.filter(target.matches) } ?? []
            let videos = matched.isEmpty ? catalog : matched
            guard !videos.isEmpty else { throw UsenetError.noVideo }
            try Task.checkCancellation()
            guard self.token == token else { return }
            if videos.count == 1, let video = videos.first, episodeTarget == nil || matched.count == 1 {
                await play(video, token: token)
            } else {
                choices = videos
                preparing = false
            }
        } catch {
            await failed(
                error, token: token,
                fallback: "Usenet playback could not start. Check the provider and try again.")
        }
    }

    private func catalog(token: UUID) async throws -> [UsenetVideo] {
        try await UsenetService.shared.prepare(
            token: token, source: input?.source, data: input?.data, name: importedName,
            passwords: input?.passwords ?? [], episodeTarget: episodeTarget,
            onStage: { [weak self] stage in
                guard self?.token == token else { return }
                self?.stage = stage
            })
    }

    /// Prepares the video again with new connections and a new local stream, for the player to
    /// reopen after a failure.
    private func reopen(_ video: UsenetVideo, token: UUID) async throws -> URL {
        guard self.token == token else { throw CancellationError() }
        error = nil
        let videos = try await catalog(token: token)
        try Task.checkCancellation()
        guard self.token == token else { throw CancellationError() }
        guard let same = videos.first(where: { $0.name == video.name && $0.length == video.length }) else {
            throw UsenetError.noVideo
        }
        return try await open(same, token: token)
    }

    private func open(_ video: UsenetVideo, token: UUID) async throws -> URL {
        try await UsenetService.shared.open(video, token: token) { [weak self] message in
            self?.error = message
        }
    }

    func choose(_ video: UsenetVideo) {
        selected = video
        choices = []
    }

    func finishChoosing() {
        guard let token, let video = selected else {
            cancel()
            return
        }
        selected = nil
        preparing = true
        operation = Task { await self.play(video, token: token) }
    }

    private func play(_ video: UsenetVideo, token: UUID) async {
        guard self.token == token else { return }
        stage = .openingVideo
        do {
            let url = try await open(video, token: token)
            try Task.checkCancellation()
            guard self.token == token else { return }
            var request = makeRequest?(url, video)
            request?.reopen = { [weak self] in
                guard let self else { throw CancellationError() }
                return try await self.reopen(video, token: token)
            }
            self.request = request
            preparing = false
        } catch {
            await failed(error, token: token, fallback: "The local video stream could not start.")
        }
    }

    private func failed(_ failure: Error, token: UUID, fallback: String) async {
        guard self.token == token else { return }
        preparing = false
        readingFile = false
        if !(failure is CancellationError) {
            error =
                (failure as? UsenetError)?.localizedDescription ?? (failure as? NZBFinderError)?
                .localizedDescription ?? fallback
        }
        await UsenetService.shared.stop(token)
    }

    func finished() {
        request = nil
        cancel()
    }

    func cancel() {
        operation?.cancel()
        operation = nil
        let previous = token
        token = nil
        selected = nil
        choices = []
        preparing = false
        readingFile = false
        makeRequest = nil
        episodeTarget = nil
        input = nil
        Task { await UsenetService.shared.stop(previous) }
    }
}

private struct UsenetPlaybackPresentation: ViewModifier {
    @Environment(AppStore.self) private var store
    @Bindable var coordinator: UsenetPlaybackCoordinator
    let onDismiss: () -> Void
    let presentationReady: Bool
    func body(content: Content) -> some View {
        // Covering the page with a picker or player must not cancel its work. Leaving the page does.
        content.onRemoval { [coordinator] in coordinator.finished() }.background {
            BuiltInPlayerPresentation(
                request: Binding(
                    get: { presentationReady ? coordinator.request : nil }, set: { coordinator.request = $0 }),
                gesturePreferences: store.playerGestures, players: [.aether],
                onDismiss: {
                    coordinator.finished()
                    onDismiss()
                }
            ) { _ in }
        }
        .sheet(
            isPresented: Binding(
                get: { presentationReady && !coordinator.choices.isEmpty },
                set: { if !$0 && presentationReady { coordinator.choices = [] } }),
            onDismiss: { coordinator.finishChoosing() }
        ) {
            NavigationStack {
                List(coordinator.choices) { video in
                    Button {
                        coordinator.choose(video)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(video.name).foregroundStyle(.primary)
                            Text(video.length.formatted(.byteCount(style: .file)))
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight: Design.minimumHitTarget, alignment: .leading)
                    }
                }.navigationTitle("Choose a Video").navigationBarTitleDisplayMode(.inline)
            }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
    }
}

extension View {
    func usenetPlayback(
        _ coordinator: UsenetPlaybackCoordinator,
        presentationReady: Bool = true,
        onDismiss: @escaping () -> Void = {}
    ) -> some View {
        modifier(
            UsenetPlaybackPresentation(
                coordinator: coordinator, onDismiss: onDismiss,
                presentationReady: presentationReady))
    }
}
