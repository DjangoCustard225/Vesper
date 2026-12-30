import SwiftUI
import UserNotifications
import VesperCore

struct DownloadsSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var deleting = false
    /// Notifications were turned off for Vesper in iOS, which doesn't ask a second time.
    @State private var notificationsBlocked = false

    /// What there is to see on the downloads page, the most pressing first.
    private var status: String {
        let records = store.downloads.records
        let running = records.count { $0.phase == .queued || $0.phase.isActive }
        let failed = records.count { $0.phase == .failed }
        let paused = records.count { $0.phase == .paused }
        if running > 0 { return "\(running) in progress" }
        if failed > 0 { return "\(failed) failed" }
        return paused > 0 ? "\(paused) paused" : ""
    }

    private func askToNotify() async {
        let center = UNUserNotificationCenter.current()
        notificationsBlocked = await center.notificationSettings().authorizationStatus == .denied
        let isAllowed =
            notificationsBlocked
            ? false : (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        if !isAllowed { DownloadOptions.shared.notifications = false }
    }

    var body: some View {
        @Bindable var httpOptions = HTTPDownloadOptions.shared
        @Bindable var usenet = UsenetDownloadOptions.shared
        @Bindable var options = DownloadOptions.shared
        @Bindable var keepAlive = DownloadKeepAlive.shared
        Form {
            DownloadStorageSection()
            Section {
                NavigationLink {
                    DownloadsView()
                } label: {
                    LabeledContent("Show Downloads", value: status)
                }
            } footer: {
                Text("Also at the top of your Library.")
            }
            Section {
                SettingsToggle(
                    "Download in Background", detail: "Plays silence so iOS keeps Vesper running",
                    isOn: $keepAlive.isOn
                )
                .onChange(of: keepAlive.isOn) { _, _ in store.downloads.backgroundSettingChanged() }
                if !keepAlive.isOn {
                    SettingsToggle(
                        "Keep Screen On", detail: "Downloads can pause when it locks",
                        isOn: $options.keepAwake
                    )
                    .onChange(of: options.keepAwake) { _, _ in store.downloads.updateIdleTimer() }
                }
            } footer: {
                Text("Music from other apps keeps playing. Uses a little more battery while downloading.")
            }
            Section {
                SettingsToggle("Notify When Finished", isOn: $options.notifications)
                    .onChange(of: options.notifications) { _, enabled in
                        if enabled { Task { await askToNotify() } }
                    }
                    .alert("Notifications are off for Vesper", isPresented: $notificationsBlocked) {
                        Button("Open Settings") {
                            guard let url = URL(string: UIApplication.openNotificationSettingsURLString)
                            else { return }
                            openURL(url)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Allow them in Settings, then turn this on again.")
                    }
            }
            Section("Network") {
                SettingsToggle(
                    "Use Mobile Data", detail: "Download without Wi-Fi",
                    isOn: Binding(
                        get: { store.downloads.allowsCellular }, set: { store.downloads.setCellular($0) }))
                SettingsToggle(
                    "Faster Downloads", detail: "Use several connections at once",
                    isOn: $httpOptions.parallel)
            }
            Section("Usenet Downloads") {
                Picker("Speed Limit", selection: $usenet.bandwidthKBps) {
                    Text("None").tag(0)
                    ForEach(speeds(including: usenet.bandwidthKBps), id: \.self) { speed in
                        Text(
                            (Double(speed) / 1024).formatted(.number.precision(.fractionLength(0...1)))
                                + " MB/s"
                        )
                        .tag(speed)
                    }
                }
                SettingsToggle(
                    "Repair Damaged Files",
                    detail: "Fix missing parts when possible",
                    isOn: $usenet.repair)
            }

            Section {
                Button("Delete All Downloads", role: .destructive) { deleting = true }.disabled(
                    store.downloads.records.isEmpty)
            }
        }.appScrollEdges().navigationTitle("Downloads").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "Delete all downloaded files and cancel transfers?", isPresented: $deleting,
                titleVisibility: .visible
            ) {
                Button("Delete All Downloads", role: .destructive) {
                    store.downloads.requestRemove(Set(store.downloads.records.map(\.id)))
                }
            }
    }

    /// The usual choices, and whatever is set now.
    private func speeds(including current: Int) -> [Int] {
        Set([1, 2, 5, 10, 25, 50].map { $0 * 1024 } + [current]).subtracting([0]).sorted()
    }
}
