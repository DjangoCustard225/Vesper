import Foundation
import VesperCore

/// Installed add-ons.
extension AppStore {
    var enabledAddons: [InstalledAddon] { addons.filter(\.isEnabled) }

    /// The add-on a newly set up one takes the place of: the same one with other options, which has another
    /// link. Nil if there is none, or it can't be told which of several.
    func earlierCopy(of addon: InstalledAddon) -> InstalledAddon? {
        let copies = addons.filter { $0.manifest.id == addon.manifest.id && $0.id != addon.id }
        return copies.first { $0.id == changingAddon } ?? (copies.count == 1 ? copies[0] : nil)
    }

    /// With `earlier`, takes its place in the list and in the catalog settings.
    func installReviewed(_ addon: InstalledAddon, replacing earlier: InstalledAddon? = nil) throws {
        guard !AddonPolicy.isCinemeta(addon) else { throw TMDBProviderError.removedProvider }
        try requireReadableAddons()
        var updated = addons
        if let index = updated.firstIndex(where: { [addon.id, earlier?.id].contains($0.id) }) {
            updated[index] = addon
        } else {
            updated.append(addon)
        }
        try SecureStorage.save(updated, for: .addons)
        addons = updated
        changingAddon = nil
        if let earlier { moveCatalogs(from: earlier, to: addon) }
    }

    /// Keeps the order, names and filters chosen for an add-on's catalogs, whose IDs start with its link.
    private func moveCatalogs(from earlier: InstalledAddon, to addon: InstalledAddon) {
        let old = HomeCatalog.idPrefix(of: earlier), new = HomeCatalog.idPrefix(of: addon)
        saveCatalogPreferences(catalogPreferences.renaming(prefix: old, to: new))
        if heroCatalogID.hasPrefix(old) { setHeroCatalog(new + heroCatalogID.dropFirst(old.count)) }
    }

    /// Whether an add-on that supplies video is installed and on.
    var hasStreamingAddon: Bool {
        enabledAddons.contains { $0.manifest.resources.contains { $0.name == "stream" } }
    }

    /// Whether anything can be played that isn't downloaded.
    var hasSources: Bool { hasStreamingAddon || UsenetService.shared.provider != nil }

    /// Opens the install page for a link from an add-on's website, and ignores any other link.
    func openAddonLink(_ url: URL) {
        guard let link = addonLink(in: url) else { return }
        incomingAddon = link
        showInstall = true
    }

    func isAddonLink(_ url: URL) -> Bool { addonLink(in: url) != nil }

    private func addonLink(in url: URL) -> String? {
        if url.scheme == "stremio" { return url.absoluteString }
        guard AppIdentity.urlSchemes.contains(url.scheme ?? "") else { return nil }
        let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        return parameters?.first { $0.name == "url" }?.value
    }

    func setEnabled(_ addon: InstalledAddon, _ enabled: Bool) {
        do { try requireReadableAddons() } catch {
            localStorageError = error.localizedDescription
            return
        }
        var updated = addons
        guard let index = updated.firstIndex(where: { $0.id == addon.id }) else { return }
        updated[index].isEnabled = enabled
        saveAddons(updated)
    }

    func remove(_ addon: InstalledAddon) {
        do { try requireReadableAddons() } catch {
            localStorageError = error.localizedDescription
            return
        }
        saveAddons(addons.filter { $0.id != addon.id })
    }

    /// Reads the saved add-ons again if they couldn't be read before.
    func requireReadableAddons() throws {
        guard !addonsWritable else { return }
        let saved = try SecureStorage.load(.addons) ?? []
        addons = saved.filter { !AddonPolicy.isCinemeta($0) }
        addonsWritable = true
    }

    /// Adds the add-ons from a backup that aren't installed here, after the installed ones, and
    /// returns how many were added.
    func importAddons(_ imported: [InstalledAddon]) throws -> Int {
        try requireReadableAddons()
        let installed = Set(addons.map(\.manifestURL))
        let added = imported.filter { !AddonPolicy.isCinemeta($0) && !installed.contains($0.manifestURL) }
        var seen = Set<URL>()
        let unique = added.filter { seen.insert($0.manifestURL).inserted }
        if !unique.isEmpty { saveAddons(addons + unique) }
        return unique.count
    }

    private func saveAddons(_ updated: [InstalledAddon]) {
        do {
            try SecureStorage.save(updated, for: .addons)
            addons = updated
            Task { await addonCache.clear() }
        } catch { localStorageError = error.localizedDescription }
    }
}

private enum TMDBProviderError: LocalizedError {
    case removedProvider

    var errorDescription: String? {
        "TMDB provides movie and show details. Add streaming, subtitle, or other catalog add-ons instead."
    }
}
