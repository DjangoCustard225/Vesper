import Foundation
import VesperCore

/// Installed add-ons.
extension AppStore {
    var enabledAddons: [InstalledAddon] { addons.filter(\.isEnabled) }

    func installReviewed(_ addon: InstalledAddon) throws {
        guard !AddonPolicy.isCinemeta(addon) else { throw TMDBProviderError.removedProvider }
        try requireReadableAddons()
        var updated = addons
        if let index = updated.firstIndex(where: { $0.id == addon.id }) {
            updated[index] = addon
        } else {
            updated.append(addon)
        }
        try SecureStorage.save(updated, for: .addons)
        addons = updated
    }

    /// Whether an add-on that supplies video is installed and on.
    var hasStreamingAddon: Bool {
        enabledAddons.contains { $0.manifest.resources.contains { $0.name == "stream" } }
    }

    /// Opens the install page for a link from an add-on's website. False for any other link.
    func openAddonLink(_ url: URL) -> Bool {
        if url.scheme == "stremio" {
            incomingAddon = url.absoluteString
        } else if AppIdentity.urlSchemes.contains(url.scheme ?? ""),
            let link = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(
                where: { $0.name == "url" })?.value
        {
            incomingAddon = link
        } else {
            return false
        }
        showInstall = true
        return true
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
        "TMDB provides movie and series metadata. Add streaming, subtitle, or other catalog add-ons instead."
    }
}
