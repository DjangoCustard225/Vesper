import SwiftUI

/// What the Trakt and SIMKL pages share about an account that is connected.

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
