import Foundation
import VesperCore

/// Home's catalogs: which are shown, in what order, and which fills the featured titles.
extension AppStore {
    /// The name of the catalog chosen for Home's featured titles, or nil if it's no longer there.
    var heroCatalogTitle: String? {
        guard heroCatalogID != HeroCatalogSelection.automaticID else { return "Automatic" }
        return catalogPresentation.availableCatalogs.first { $0.id == heroCatalogID }.map(catalogTitle)
    }
    var heroItems: [MediaItem] { catalogPresentation.heroItems }

    func setHeroCatalog(_ id: String) {
        let previous = catalogPreferences.requests(availableCatalogs, heroID: heroCatalogID)
        do {
            try SecureStorage.save(id, for: .heroCatalog)
            heroCatalogID = id
            if previous != catalogPreferences.requests(availableCatalogs, heroID: id) {
                homeCatalogRevision = UUID()
            }
        } catch { localStorageError = error.localizedDescription }
    }

    @discardableResult
    func saveCatalogPreferences(_ proposed: CatalogPreferences) -> Bool {
        guard catalogsWritable else {
            localStorageError = StorageError.unreadable.localizedDescription
            return false
        }
        var proposed = proposed
        proposed.groups = proposed.groups.map {
            CombinedCatalog(
                id: $0.id, name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines), members: $0.members)
        }
        for (id, var customization) in proposed.customizations {
            customization.name = customization.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            if customization.name?.isEmpty == true { customization.name = nil }
            customization.filters = customization.filters.filter { !$0.value.isEmpty }
            proposed.customizations[id] = customization == CatalogCustomization() ? nil : customization
        }
        if proposed.order.isEmpty, !proposed.customizations.isEmpty || !proposed.groups.isEmpty {
            proposed.order = catalogs.map(\.id)
        }
        guard proposed != catalogPreferences else { return true }
        do {
            let previous = catalogPreferences.requests(availableCatalogs, heroID: heroCatalogID)
            try SecureStorage.save(proposed, for: .catalogPreferences)
            catalogPreferences = proposed
            catalogLayoutRevision = UUID()
            if previous != proposed.requests(availableCatalogs, heroID: heroCatalogID) {
                homeCatalogRevision = UUID()
            }
            return true
        } catch {
            localStorageError = error.localizedDescription
            return false
        }
    }

    /// Home is asked for again after this long, once Vesper is back on screen.
    private static let homeLifetime: TimeInterval = 3600

    /// iOS can keep Vesper suspended for days, so coming back doesn't always start it afresh. Home's
    /// rows and Up Next are asked for again, and what is on screen stays until the new titles arrive.
    func refreshIfStale(now: Date = Date()) {
        guard let homeLoaded, now.timeIntervalSince(homeLoaded) > Self.homeLifetime, !isLoading,
            downloads.networkAvailable, !PlaybackAudioOwnership.isActive
        else { return }
        homeFreshness = UUID()
        Task { await refresh() }
    }

    func refresh(preservingUnchanged: Bool = false) async {
        if !preservingUnchanged || homeLoaded == nil { homeLoaded = Date() }
        await home.load(
            catalogs: catalogPreferences.requested(availableCatalogs, heroID: heroCatalogID),
            preservingUnchanged: preservingUnchanged
        ) { catalog in
            catalogSource(catalog)
        }
        // The shelf widget can show Home catalogs.
        WidgetPublisher.shared.schedule(store: self)
    }
}
