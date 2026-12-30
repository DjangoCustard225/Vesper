import SwiftUI
import VesperCore

/// A sheet with a title's or an episode's full description.
struct AboutDescriptionView: View {
    let title: String
    /// A line under the title, such as "Movie · 2026 · Adventure".
    var facts: String? = nil
    let description: String

    var body: some View {
        TextSheet {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 6) {
                    Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let facts, !facts.isEmpty {
                        // Bright enough to read with a video behind the glass.
                        Text(facts).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    }
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Text(description).font(.body).lineSpacing(5).textSelection(.enabled)
            }
        }
    }
}

extension MediaItem {
    /// "Movie · 2026 · Adventure, Drama", leaving out what isn't known.
    var factsLine: String {
        let year = releaseInfo.map { String($0.prefix { $0.isNumber }) } ?? ""
        let genres = (genres ?? []).prefix(2).joined(separator: ", ")
        return [typeLabel, year, genres].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
