import SwiftUI
import VesperCore

// The parts the Trakt and SIMKL pages share.

/// A problem with an account, in the section it belongs to.
struct TrackingIssueNotice: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: "exclamationmark.circle").font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
            Text(message).font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

/// Offers to track with a service that is connected while another is in use.
struct TrackingUseSection: View {
    @Environment(AppStore.self) private var store
    let service: TrackingService

    var body: some View {
        if store.activeTrackingService != service {
            Section {
                Button("Track With \(service.title)") { store.activeTrackingService = service }
            } footer: {
                Text("Connected, but not in use.")
            }
        }
    }
}

struct TrackingSyncSection: View {
    let service: String
    let isSyncing: Bool
    let canSync: Bool
    let lastSynced: Date?
    /// Said while there is no date.
    var neverSynced = "Never"
    /// What was watched here that the service doesn't know of yet.
    let unsent: () -> [TraktHistoryChange]
    let discardUnsent: (UUID) -> Void
    let issue: String?
    let sync: () async -> Void

    var body: some View {
        Section("Sync") {
            Button {
                Task { await sync() }
            } label: {
                HStack {
                    Text(isSyncing ? "Syncing…" : "Sync Now")
                    Spacer()
                    if isSyncing { ProgressView().accessibilityHidden(true) }
                }
            }
            .disabled(isSyncing || !canSync)
            LabeledContent("Last Synced") {
                Group {
                    if let lastSynced {
                        Text(lastSynced, format: .relative(presentation: .named))
                    } else {
                        Text(neverSynced)
                    }
                }
                .foregroundStyle(.secondary)
            }
            if !unsent().isEmpty {
                NavigationLink {
                    TrackingPendingChangesView(service: service, changes: unsent, discard: discardUnsent)
                } label: {
                    LabeledContent("Unsent Changes", value: String(unsent().count))
                }
            }
            if let issue { TrackingIssueNotice(title: "Sync needs attention", message: issue) }
        }
    }
}

struct TrackingPreferencesSection: View {
    @Binding var syncsHistory: Bool
    @Binding var updatesWhileWatching: Bool
    let issue: String?

    var body: some View {
        Section("Preferences") {
            SettingsToggle(
                "Sync History", detail: "Keep watched titles up to date", isOn: $syncsHistory)
            SettingsToggle(
                "Update While Watching", detail: "Save your place as you watch", isOn: $updatesWhileWatching)
            if let issue {
                TrackingIssueNotice(title: "Updates while watching need attention", message: issue)
            }
        }
    }
}

/// Ways to change the account. Both leave it, so both ask first.
struct TrackingAccountSection: View {
    private enum Action { case switchAccount, disconnect }

    let service: String
    let website: URL
    /// Signs out, and says whether it worked.
    let disconnect: () async -> Bool
    let signIn: () -> Void
    @State private var action: Action?
    @State private var working = false

    var body: some View {
        Section {
            WebsiteLink(title: "Manage on \(service)", url: website)
            Button("Switch Account") { action = .switchAccount }
            Button("Disconnect \(service)", role: .destructive) { action = .disconnect }
        }
        .disabled(working)
        .confirmationDialog(
            action == .switchAccount ? "Switch \(service) account?" : "Disconnect \(service)?",
            isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
            titleVisibility: .visible
        ) {
            if let action {
                Button(
                    action == .switchAccount ? "Switch Account" : "Disconnect",
                    role: action == .disconnect ? .destructive : nil
                ) { leave(for: action) }
            }
        } message: {
            Text("Your watch history here is kept. Changes not yet sent to \(service) are discarded.")
        }
    }

    private func leave(for action: Action) {
        working = true
        Task {
            let left = await disconnect()
            working = false
            if left, action == .switchAccount { signIn() }
        }
    }
}
