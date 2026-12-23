import SwiftUI
import VesperCore

/// Watched changes waiting to reach a service, each of which can be given up on.
struct TrackingPendingChangesView: View {
    let service: String
    /// Read as the list redraws, so changes leave it as they are sent.
    let changes: () -> [TraktHistoryChange]
    let discard: (UUID) -> Void
    @State private var discarding: TraktHistoryChange?

    var body: some View {
        List(changes()) { change in
            VStack(alignment: .leading, spacing: 5) {
                Text(change.media.name).font(.headline)
                Text(actionLabel(change)).font(.subheadline).foregroundStyle(.secondary)
                if let episode = episodeLabel(change) {
                    Text(episode)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(change.date, format: .relative(presentation: .named)).font(.caption)
                    .foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine)
                .swipeActions(allowsFullSwipe: false) {
                    Button("Discard", role: .destructive) { discarding = change }.tint(.red)
                }
        }
        .overlay {
            if changes().isEmpty {
                ContentUnavailableView("No Unsent Changes", systemImage: "checkmark.circle")
            }
        }
        .appScrollEdges().navigationTitle("Unsent Changes").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Discard this unsent change?",
            isPresented: Binding(
                get: { discarding != nil }, set: { if !$0 { discarding = nil } }
            ), titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) {
                if let discarding { discard(discarding.id) }
                discarding = nil
            }
        } message: {
            Text("It won’t be sent to \(service). Your watch history here is kept.")
        }
    }

    private func actionLabel(_ change: TraktHistoryChange) -> String {
        switch change.action {
        case .watched: "Mark as watched"
        case .unwatched: "Mark as unwatched"
        case .stopped: "Playback completion"
        }
    }

    private func episodeLabel(_ change: TraktHistoryChange) -> String? {
        guard change.media.type == "series", let parts = change.videoID?.split(separator: ":"),
            parts.count >= 3, let season = Int(parts[parts.count - 2]), season >= 0,
            let episode = Int(parts[parts.count - 1]), episode > 0
        else { return nil }
        return "Season \(season), Episode \(episode)"
    }
}
