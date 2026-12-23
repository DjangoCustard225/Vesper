import SwiftUI
import UserNotifications
import VesperCore

struct DownloadsSettingsView: View {
    @Environment(AppStore.self) private var store
    /// Left out when this was opened from the downloads themselves.
    var linksToDownloads = true
    @State private var deleting = false

    private var waiting: Int { store.downloads.records.count { $0.phase != .completed } }

    var body: some View {
        @Bindable var httpOptions = HTTPDownloadOptions.shared
        @Bindable var options = UsenetDownloadOptions.shared
        Form {
            DownloadStorageSection()
            if linksToDownloads {
                Section {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        LabeledContent("Show Downloads", value: waiting == 0 ? "" : "\(waiting) in progress")
                    }
                } footer: {
                    Text("Also at the top of your Library.")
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
                Picker("Speed Limit", selection: $options.bandwidthKBps) {
                    Text("None").tag(0)
                    ForEach(speeds(including: options.bandwidthKBps), id: \.self) { speed in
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
                    isOn: $options.repair)
                SettingsToggle(
                    "Keep Screen On", detail: "Downloads pause when it locks",
                    isOn: $options.keepAwake
                )
                .onChange(of: options.keepAwake) { _, _ in store.downloads.updateUsenetIdleTimer() }
                SettingsToggle(
                    "Notify When Finished", isOn: $options.notifications
                )
                .onChange(of: options.notifications) { _, enabled in
                    if enabled {
                        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
                            @Sendable granted, _ in
                            if !granted {
                                Task { @MainActor in UsenetDownloadOptions.shared.notifications = false }
                            }
                        }
                    }
                }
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
