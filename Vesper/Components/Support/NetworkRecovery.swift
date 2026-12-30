import Network
import UIKit
import VesperCore

/// Counts the moments something that failed is worth trying again: the network coming back, and the
/// app returning to the foreground. Failed pictures and Home rows watch the count and load again when
/// it changes; ones that loaded don't watch it, so they never redraw for it.
///
/// It also has pictures and title details load over new connections whenever the network changes or the app comes
/// back from the background, as the open ones may have died without saying so. Started at launch.
@MainActor @Observable final class NetworkRecovery {
    static let shared = NetworkRecovery()

    /// Never zero, so watchers can use zero for "not watching".
    private(set) var revision = 1
    /// On Wi-Fi or a cable, and not in Low Data Mode.
    private(set) var isUnmetered = false
    /// In Low Data Mode.
    private var isConstrained = false
    /// How many screens ahead posters are fetched: several on Wi-Fi, where it hides the wait for a
    /// distant server, one on mobile data or while saving power, and none in Low Data Mode.
    var prefetchReach: Int { isConstrained ? 0 : isUnmetered && !PowerSaving.shared.isOn ? 3 : 1 }
    /// On Wi-Fi without Low Data Mode, where a whole video can be loaded ahead.
    var loadsFreely: Bool { isUnmetered && !isConstrained }
    /// How many of a row's title pages are readied before one is opened. Each means several pictures to
    /// download and read for text, so mobile data gets a few, and none are while saving data or power.
    var titlePagesAhead: Int { isConstrained || PowerSaving.shared.isOn ? 0 : isUnmetered ? 6 : 2 }
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var online = true
    /// The interfaces the last path used, such as Wi-Fi or cellular; nil before the first report.
    @ObservationIgnored private var interfaces: [NWInterface.InterfaceType]?
    @ObservationIgnored private var wasInBackground = false
    /// Renews the connections to the services that supply titles.
    @ObservationIgnored private var renewServices: (@MainActor () async -> Void)?
    @ObservationIgnored private var observers: [NotificationCenter.ObservationToken] = []

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let interfaces = path.availableInterfaces.map(\.type)
            let constrained = path.isConstrained, unmetered = satisfied && !path.isExpensive && !constrained
            Task { @MainActor in
                self?.update(isConstrained: constrained, isUnmetered: unmetered)
                self?.update(online: satisfied, interfaces: interfaces)
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.vesper.network-recovery", qos: .utility))
        let center = NotificationCenter.default
        observers = [
            center.addObserver(of: UIApplication.self, for: .didEnterBackground) { [weak self] _ in
                self?.wasInBackground = true
            },
            center.addObserver(of: UIApplication.self, for: .didBecomeActive) { [weak self] _ in
                guard let self else { return }
                // Only a real return from the background, not Control Center or an alert.
                if wasInBackground { renewConnections() }
                wasInBackground = false
                revision += 1
            },
        ]
    }

    /// Starts watching. Called at launch, so a network change is noticed before anything has failed.
    static func start(renewServices: @escaping @MainActor () async -> Void) {
        shared.renewServices = renewServices
        Task { await ArtworkDataClient.shared.connectToTMDB() }
    }

    private func update(online: Bool, interfaces: [NWInterface.InterfaceType]) {
        let previous = self.interfaces
        self.interfaces = interfaces
        defer { self.online = online }
        if let previous, previous != interfaces { renewConnections() }
        // Only the change from offline to online counts as a reason to try again; changes such as
        // Wi-Fi to cellular don't make a failed load any likelier to work.
        if online, !self.online { revision += 1 }
    }

    /// Set only when they change, as every row on screen reads them.
    private func update(isConstrained: Bool, isUnmetered: Bool) {
        if isConstrained != self.isConstrained { self.isConstrained = isConstrained }
        if isUnmetered != self.isUnmetered { self.isUnmetered = isUnmetered }
    }

    private func renewConnections() {
        Task {
            await renewServices?()
            await ArtworkDataClient.shared.renewConnections()
            await ArtworkDataClient.shared.connectToTMDB()
        }
    }
}
