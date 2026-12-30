import SwiftUI
import VesperCore

/// A hero title made ready to show: its details, and its logo already decoded.
struct HeroPresentation {
    let media: MediaItem
    let titleImage: Image?
    let metadataRevision: String
    /// A backdrop without the title printed on it, when one was asked for and is ready to show.
    var textlessBackdropURL: String? = nil
    /// The details and every picture asked for arrived, so there's no reason to prepare it again.
    var isComplete = false

    /// `textlessBackdrop` also loads a title-free backdrop alongside the logo, so artwork that
    /// carries a title overlay can switch to it in the same moment the title appears.
    @MainActor static func prepare(
        _ item: MediaItem, store: AppStore, priority: ArtworkPriority = .visible,
        textlessBackdrop: Bool = false
    ) async -> HeroPresentation {
        var media = item
        var image: Image?
        var backdrop: String?
        var isComplete = false
        if let details = try? await store.enrichedMetadata(for: item), !Task.isCancelled {
            media = details.applying(to: item)
            media.poster = item.poster
            media.background = item.background
            let logoURL = details.titleLogoURL.flatMap { try? AddonURL.http($0) }
            let backdropURL =
                textlessBackdrop && details.textlessBackdropURL != item.background
                ? details.textlessBackdropURL.flatMap { try? AddonURL.http($0) } : nil
            // Both load at once; a backdrop that fails keeps the card on its current artwork.
            async let logo = logoURL.asyncMap {
                try? await ArtworkPipeline.shared.image(for: $0, priority: priority)
            }
            async let plain = backdropURL.asyncMap {
                try? await ArtworkPipeline.shared.image(for: $0, priority: priority)
            }
            let (loadedLogo, loadedBackdrop) = await (logo, plain)
            if !Task.isCancelled {
                image = loadedLogo.flatMap { $0 }.map(Image.init(uiImage:))
                if loadedBackdrop.flatMap({ $0 }) != nil { backdrop = details.textlessBackdropURL }
                isComplete =
                    (logoURL == nil || image != nil) && (backdropURL == nil || backdrop != nil)
            }
        }
        return HeroPresentation(
            media: media, titleImage: image,
            metadataRevision: store.metadataRevision(for: [store.detailsCacheID(item)]),
            textlessBackdropURL: backdrop, isComplete: isComplete)
    }
}

extension Optional {
    fileprivate func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}
