import Foundation
import VesperCore

/// iOS can start Vesper in the background before the device is first unlocked after a restart. Nothing
/// saved can be read then, and the same running copy is what opens later.
extension AppStore {
    /// Reads everything again once the device has been unlocked. Does nothing after a normal launch.
    func recoverFromLockedLaunch() async {
        guard openedWhileLocked else { return }
        let keychain = SecureStorage.snapshot()
        guard keychain.isReadable else { return }
        openedWhileLocked = false
        localStorageError = nil
        do {
            try requireReadableAddons()
            if let hero = try keychain.load(.heroCatalog) { heroCatalogID = hero }
            if !catalogsWritable {
                catalogPreferences = try keychain.load(.catalogPreferences) ?? CatalogPreferences()
                catalogsWritable = true
                catalogLayoutRevision = UUID()
                homeCatalogRevision = UUID()
            }
        } catch { localStorageError = error.localizedDescription }
        reloadCredentials()
        setupFinished = AppPreferenceStorage.setupFinished()
        await history.retryLoading()
        if !libraryWritable { loadLibrary() }
        await waitUntilLoaded()
    }
}
