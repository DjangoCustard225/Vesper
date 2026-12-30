import SafariServices
import SwiftUI

/// Signing in to Trakt or SIMKL: copy a code, approve Vesper on the website, and the sheet closes itself.
struct TrackingSignInSheet: View {
    struct Code: Equatable {
        let text: String
        let website: URL
    }

    let service: String
    /// Nil until the service has given one.
    let code: Code?
    let isAuthorizing: Bool
    /// Approved, while the account itself is still being read.
    let isApproved: Bool
    /// Signed in with nothing left to do.
    let isFinished: Bool
    let error: String?
    /// Where someone signed in to the wrong account can sign out, and what the button there says.
    let signOut: (title: String, website: URL)
    let start: () -> Void
    let cancel: () -> Void
    var finished: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var website: URL?
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            GeometryReader { viewport in
                ScrollView {
                    ZStack {
                        if let code {
                            VStack(spacing: 24) { approval(code) }.transition(.opacity)
                        } else if let error, !isAuthorizing {
                            VStack(spacing: 24) {
                                TrackingIssueNotice(title: "Couldn’t connect", message: error)
                                Button("Try Again", action: start).buttonStyle(.glass)
                            }
                            .transition(.opacity)
                        } else {
                            ProgressView("Connecting to \(service)…").transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: code)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: isAuthorizing)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity, minHeight: max(0, viewport.size.height - 48))
                    .padding(24)
                }.appScrollEdges()
            }
            .navigationTitle("Connect \(service)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
        .onAppear(perform: start)
        .onDisappear(perform: cancel)
        .onChange(of: code) { _, _ in copied = false }
        .onChange(of: isAuthorizing) { _, authorizing in
            guard !authorizing else { return }
            if isFinished {
                website = nil
                finished()
                dismiss()
            } else if error == nil {
                // An attempt left over from before this sheet opened has only now ended.
                start()
            }
        }
        .sheet(isPresented: Binding(get: { website != nil }, set: { if !$0 { website = nil } })) {
            if let website { SafariPage(url: website).ignoresSafeArea() }
        }
    }

    @ViewBuilder private func approval(_ code: Code) -> some View {
        Text("Copy the code, open \(service), and approve Vesper.")
            .foregroundStyle(.secondary).multilineTextAlignment(.center)
        Button {
            copy(code)
        } label: {
            VStack(spacing: 10) {
                Text(code.text).font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.6)
                Label(copied ? "Copied" : "Tap to copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.footnote).foregroundStyle(.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: copied)
            }.padding(24).frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 24))
            .accessibilityLabel("Copy \(service) code").accessibilityValue(code.text)
        Button {
            copy(code)
            website = code.website
        } label: {
            HStack(spacing: 6) {
                Text("Open \(service)")
                Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.headline).frame(maxWidth: .infinity, minHeight: 44).accentButtonForeground()
        }.buttonStyle(.glassProminent).buttonBorderShape(.capsule)
        ProgressView(isApproved ? "Finishing connection…" : "Waiting for approval…")
            .font(.footnote).foregroundStyle(.secondary)
        DisclosureGroup("Use another account") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sign out of \(service) on its website, then come back and open \(service) again.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(signOut.title) { website = signOut.website }.frame(minHeight: 44)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }.font(.subheadline)
        Text("\(service) will receive your watch history and what you play.")
            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func copy(_ code: Code) {
        UIPasteboard.general.string = code.text
        Haptics.play(.success)
        copied = true
    }
}

private struct SafariPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
