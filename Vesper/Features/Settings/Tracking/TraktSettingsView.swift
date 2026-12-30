import SwiftUI

struct TraktSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var signingIn = false
    /// The account was connected already, and its sign-in had only expired.
    @State private var isSigningInAgain = false

    private var connectionIssue: Bool {
        !store.trakt.isConnected || store.trakt.needsReconnect || store.trakt.state.account == nil
    }

    private var connectionStatus: String {
        if store.trakt.isAuthorizing { return "Connecting…" }
        if store.trakt.needsReconnect { return "Sign in again" }
        if !store.trakt.isConnected { return "Not connected" }
        if store.trakt.state.account == nil, store.trakt.error != nil { return "Needs attention" }
        return "Connected"
    }

    var body: some View {
        @Bindable var trakt = store.trakt
        Form {
            SettingsIntro(
                title: "Trakt", text: "Syncs what you’ve watched across your devices.",
                symbol: "checkmark", status: connectionStatus,
                // "Connected" is enough; the account's name can still be on its way.
                isConnected: store.trakt.isAuthorizing ? nil : connectionStatus == "Connected")
            Section {
                if let account = trakt.state.account, trakt.isConnected {
                    LabeledContent("Account", value: account.displayName)
                }
                if !trakt.isConnected || trakt.needsReconnect {
                    Button(trakt.needsReconnect ? "Sign In Again" : "Connect Trakt") {
                        isSigningInAgain = trakt.isConnected
                        signingIn = true
                    }
                    .disabled(trakt.isAuthorizing)
                }
                if connectionIssue, let error = trakt.error {
                    TrackingIssueNotice(title: "Connection needs attention", message: error)
                }
            }
            if trakt.isConnected {
                TrackingUseSection(service: .trakt)
                TrackingSyncSection(
                    service: "Trakt", isSyncing: trakt.isSyncing,
                    canSync: !trakt.needsReconnect && !trakt.isAuthorizing && trakt.enabled,
                    lastSynced: trakt.state.lastSyncedAt, unsent: { store.trakt.state.pending },
                    discardUnsent: store.trakt.discard, issue: connectionIssue ? nil : trakt.error
                ) {
                    await store.syncTrakt(force: true)
                    Haptics.play(trakt.error == nil ? .success : .error)
                }
                TrackingPreferencesSection(
                    syncsHistory: $trakt.syncHistory, updatesWhileWatching: $trakt.scrobbling,
                    issue: trakt.scrobbleError)
                TrackingAccountSection(
                    service: "Trakt", website: URL(string: "https://app.trakt.tv/settings/apps")!,
                    disconnect: {
                        await store.disconnectTrakt()
                        return !store.trakt.isConnected
                    },
                    signIn: {
                        isSigningInAgain = false
                        signingIn = true
                    }
                )
                .disabled(trakt.isAuthorizing)
            }
        }
        .appScrollEdges().navigationTitle("Trakt").navigationBarTitleDisplayMode(.inline)
        .onChange(of: trakt.syncHistory) { _, enabled in if enabled { syncAgain() } }
        .onChange(of: trakt.scrobbling) { _, enabled in if enabled { syncAgain() } }
        .sheet(isPresented: $signingIn) { signInSheet }
        .task { await store.trakt.verify(force: true) }
    }

    private func syncAgain() {
        Task { await store.syncTrakt(force: true) }
    }

    private var signInSheet: some View {
        let trakt = store.trakt
        return TrackingSignInSheet(
            service: "Trakt",
            code: trakt.deviceCode.map { .init(text: $0.userCode, website: $0.verificationURL) },
            isAuthorizing: trakt.isAuthorizing, isApproved: trakt.isConnected,
            isFinished: trakt.isConnected && trakt.state.account != nil && !trakt.needsReconnect,
            error: trakt.error, signOut: ("Sign Out of Trakt", URL(string: "https://trakt.tv/signout")!),
            start: store.connectTrakt, cancel: trakt.cancelSignIn
        ) {
            store.signedIn(to: .trakt, again: isSigningInAgain)
        }
    }
}
