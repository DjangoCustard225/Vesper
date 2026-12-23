import SwiftUI
import VesperCore

/// The one thing to do with a download now: pause, resume, retry, play, or answer what it is waiting on.
struct DownloadTransferAction: View {
    @Environment(AppStore.self) private var store
    let record: DownloadRecord
    /// Wide and white for a page of its own; otherwise a small circle for a row.
    var prominent = false
    var play: (() -> Void)? = nil
    @State private var choosingFile = false
    @State private var enteringPassword = false
    @State private var password = ""
    private var action: DownloadTransferPresentation.Action {
        DownloadTransferPresentation(record: record).action
    }

    private var label: some View {
        Label(record.phase == .pausing ? "Pausing…" : action.title, systemImage: action.symbol)
    }

    var body: some View {
        Group {
            if prominent {
                Button(action: perform) { label.frame(maxWidth: .infinity, minHeight: 24) }
                    .buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .foregroundStyle(.black)
            } else {
                // Not glass: that is drawn apart from its row, so touching and holding the row lifted
                // only this button and hid the rest.
                Button(action: perform) {
                    label.labelStyle(.iconOnly).frame(width: 36, height: 36)
                        .background(.white.opacity(0.14), in: Circle())
                        .contentShape(Circle().inset(by: -4))
                }
                .buttonStyle(.plain)
            }
        }
        .contentTransition(.symbolEffect(.replace))
        .disabled(record.phase == .pausing || (action == .play && play == nil))
        .accessibilityLabel(action.title + " download")
        .sheet(isPresented: $choosingFile) {
            // Laid out like the source picker: the release's videos as cards.
            NavigationStack {
                SourceResultsScrollView {
                    Text("This release has more than one video. Choose the one to download.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                    ForEach(record.usenetFiles ?? [], id: \.self) { name in
                        Button {
                            store.downloads.selectUsenetFile(record.id, name: name)
                            choosingFile = false
                        } label: {
                            Text(name).font(.headline.weight(.semibold)).foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .modifier(SourceCardSurface())
                        }
                        .buttonStyle(.plain).accessibilityHint("Downloads this video")
                    }
                }
                .navigationTitle("Choose Video").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { choosingFile = false } }
                }
            }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .alert("Archive Password", isPresented: $enteringPassword) {
            SecureField("Password", text: $password)
            Button("Cancel", role: .cancel) { password = "" }
            Button("Continue") {
                store.downloads.setArchivePassword(record.id, password: password)
                password = ""
            }.disabled(password.isEmpty)
        }
    }

    private func perform() {
        switch action {
        case .pause:
            Haptics.play(.light)
            store.downloads.requestPause(record.id)
        case .resume, .retry:
            Haptics.play(.light)
            store.downloads.requestResume(record.id)
        case .play: play?()
        case .chooseVideo: choosingFile = true
        case .enterPassword: enteringPassword = true
        }
    }
}
