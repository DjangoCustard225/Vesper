import SwiftUI
import VesperCore

/// Someone's profiles elsewhere, such as IMDb and Instagram.
struct PersonLinksRow: View {
    /// Added on each side of a logo, so it is easy to tap.
    private static let touchMargin: CGFloat = 9

    let person: PersonReference
    let links: [PersonLink]

    var body: some View {
        if links.isEmpty {
            Link("View Profile", destination: person.website).font(.subheadline.weight(.medium))
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(links) { link in
                        Button {
                            openPreferringApp(link.url)
                        } label: {
                            PersonLinkGlyph(site: link.site)
                                .padding(.horizontal, Self.touchMargin).frame(height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(link.site.rawValue)
                        .accessibilityHint("Opens \(person.name) on \(link.site.rawValue)")
                        .accessibilityAddTraits(.isLink)
                    }
                }
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // The logos, not their touch areas, line up with the text above.
            .padding(.leading, -Self.touchMargin)
        }
    }
}
