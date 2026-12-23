import SwiftUI

/// A row that leaves the app for a website, marked by a slanting arrow.
struct WebsiteLink: View {
    let title: String
    let url: URL
    /// Names the website beside the arrow, where the title doesn't.
    var showsSite = false

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(.white)
                Spacer(minLength: 8)
                if showsSite { Text(site).foregroundStyle(.secondary).lineLimit(1) }
                Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityHint("Opens a website")
    }

    private var site: String {
        let host = url.host() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
