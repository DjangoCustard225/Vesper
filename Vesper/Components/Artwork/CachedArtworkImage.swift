import SwiftUI
import VesperCore

/// A picture from the web, like SwiftUI's `AsyncImage`, but from Vesper's cache, decoded at the size it
/// is shown, and tried again after passing failures.
struct CachedArtworkImage<Content: View>: View {
    let url: URL?
    var decodeSize: ArtworkDecodeSize? = nil
    var fadesIn = false
    var retainsPreviousImage = false
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = AsyncImagePhase.empty
    private struct Request: Hashable {
        let url: URL?
        let size: ArtworkDecodeSize?
        /// Moves on when a failed picture is worth another try.
        let retry: Int
    }

    private var request: Request {
        Request(url: url, size: decodeSize, retry: retries)
    }
    @State private var loadedRequest: Request?
    @State private var retries = 0

    /// The picture last shown. One found in memory is kept here, without a change of state, so a card
    /// scrolling in with its picture ready is drawn once rather than three times.
    @State private var shown = Shown()

    @MainActor private final class Shown {
        var request: Request?
        var image: Image?
    }

    private var displayedPhase: AsyncImagePhase {
        // Once loading starts, phase owns presentation so a cache insertion cannot skip the fade.
        if loadedRequest == request { return phase }
        if shown.request == request, let image = shown.image { return .success(image) }
        if let url, let image = ArtworkPipeline.shared.cachedImage(for: url, size: decodeSize) {
            let image = Image(uiImage: image)
            shown.request = request
            shown.image = image
            return .success(image)
        }
        if retainsPreviousImage, let image = shown.image { return .success(image) }
        return .empty
    }

    var body: some View {
        let displayed = displayedPhase
        ZStack {
            content(displayed)
                .id(displayed.image != nil)
                .transition(fadesIn ? .opacity : .identity)
        }.task(id: request) {
            await load(request)
        }
        // Only a failed picture watches for the network or the app coming back, so loaded ones never
        // redraw for it. Failing, or loading, switches between zero and the count; only the count
        // moving on while the picture is still failed is a reason to try again.
        .onChange(of: phase.image == nil && phase.error != nil ? NetworkRecovery.shared.revision : 0) {
            previous, revision in
            if previous != 0, revision != 0 { retries += 1 }
        }
    }

    private func load(_ request: Request) async {
        guard let url else {
            shown.request = nil
            shown.image = nil
            withTransaction(Transaction(animation: nil)) {
                loadedRequest = nil
                phase = .empty
            }
            return
        }
        // Already on screen, from memory.
        if shown.request == request, shown.image != nil {
            if phase.error != nil { phase = .empty }
            return
        }
        if let image = ArtworkPipeline.shared.cachedImage(for: url, size: decodeSize) {
            withTransaction(Transaction(animation: nil)) { show(Image(uiImage: image), for: request) }
            return
        }
        withTransaction(Transaction(animation: nil)) {
            loadedRequest = request
            if retainsPreviousImage, let image = shown.image {
                phase = .success(image)
            } else {
                phase = .empty
            }
        }
        var attempt = 0
        while !Task.isCancelled {
            do {
                let image = try await ArtworkPipeline.shared.image(for: url, size: decodeSize)
                guard !Task.isCancelled else { return }
                withAnimation(fadesIn && !reduceMotion ? .easeOut(duration: 0.22) : nil) {
                    show(Image(uiImage: image), for: request)
                }
                return
            } catch {
                guard !Task.isCancelled else { return }
                if ArtworkFailure.isPermanent(error) {
                    fail(error)
                    return
                }
                // A passing failure: keep the loading look and try again shortly, a few times.
                // After that the picture shows as failed until the network or the app comes back.
                guard let delay = ArtworkFailure.retryDelay(afterAttempt: attempt) else {
                    fail(error)
                    return
                }
                attempt += 1
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func show(_ image: Image, for request: Request) {
        shown.request = request
        shown.image = image
        loadedRequest = request
        phase = .success(image)
    }

    private func fail(_ error: Error) {
        if !retainsPreviousImage || phase.image == nil { phase = .failure(error) }
    }
}
