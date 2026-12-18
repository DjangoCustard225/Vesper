import Network
import SwiftUI
import UIKit
import VesperCore

/// Counts the moments something that failed is worth trying again: the network coming back, and the
/// app returning to the foreground. Failed pictures and Home rows watch the count and load again when
/// it changes; ones that loaded don't watch it, so they never redraw for it.
///
/// It also has pictures download over new connections whenever the network changes or the app comes
/// back from the background, as the open ones may have died without saying so. Started at launch.
@MainActor @Observable final class NetworkRecovery {
    static let shared = NetworkRecovery()

    /// Never zero, so watchers can use zero for "not watching".
    private(set) var revision = 1
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var online = true
    /// The interfaces the last path used, such as Wi-Fi or cellular; nil before the first report.
    @ObservationIgnored private var interfaces: [NWInterface.InterfaceType]?
    @ObservationIgnored private var wasInBackground = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let interfaces = path.availableInterfaces.map(\.type)
            Task { @MainActor in self?.update(online: satisfied, interfaces: interfaces) }
        }
        monitor.start(queue: DispatchQueue(label: "app.vesper.network-recovery", qos: .utility))
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
            ) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.wasInBackground = true }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main)
            {
                [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Only a real return from the background, not Control Center or an alert.
                    if self.wasInBackground { Self.renewConnections() }
                    self.wasInBackground = false
                    self.revision += 1
                }
            },
        ]
    }

    /// Starts watching. Called at launch, so a network change is noticed before anything has failed.
    static func start() { _ = shared }

    private func update(online: Bool, interfaces: [NWInterface.InterfaceType]) {
        let previous = self.interfaces
        self.interfaces = interfaces
        defer { self.online = online }
        if let previous, previous != interfaces { Self.renewConnections() }
        // Only the change from offline to online counts as a reason to try again; changes such as
        // Wi-Fi to cellular don't make a failed load any likelier to work.
        if online, !self.online { revision += 1 }
    }

    private static func renewConnections() {
        Task { await ArtworkDataClient.shared.renewConnections() }
    }
}
