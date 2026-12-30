import SwiftUI
import VesperCore

/// A title's people with portraits.
struct TitlePeople: Equatable {
    let cast: [PersonReference]
    let crew: [PersonReference]
    /// The leading actors, then the director and others who come first in the crew.
    let leading: [PersonReference]
    /// Their portraits, as the row reads ahead for them.
    let artwork: [MediaItem]

    init(_ details: MetadataEnrichment) {
        cast = details.cast.compactMap {
            PersonReference(
                $0, name: $0.name, roles: $0.character?.replacing(" (voice)", with: ""),
                portrait: $0.portraitURL)
        }
        let listed = Set(cast.map(\.id))
        crew = (details.crew ?? []).compactMap {
            PersonReference(
                $0, name: $0.name, roles: $0.jobs.joined(separator: ", "), portrait: $0.portraitURL)
        }
        // Someone who also acts in it is in the row once.
        .filter { !listed.contains($0.id) }
        leading = Array(cast.prefix(12) + crew.prefix(10))
        artwork = leading.map {
            MediaItem(id: $0.id, type: "person", name: $0.name, poster: $0.portraitURL.absoluteString)
        }
    }
}

/// Keeps a page's people. A long series lists hundreds, and the page is drawn again as it fills in.
@MainActor final class TitlePeopleMemory {
    private var details: MetadataEnrichment?
    private var people: TitlePeople?

    func people(of details: MetadataEnrichment) -> TitlePeople {
        if let people, self.details == details { return people }
        let people = TitlePeople(details)
        self.details = details
        self.people = people
        return people
    }
}

/// The people in a title and those who made it, in one row of portraits.
struct CastAndCrewView: View {
    let people: TitlePeople
    @State private var prefetch = ArtworkPrefetchState()
    @Environment(\.posterWidth) private var width
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if !people.leading.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink {
                    AllCastAndCrewView(cast: people.cast, crew: people.crew)
                } label: {
                    CatalogHeading(title: "Cast & Crew")
                }
                .buttonStyle(.card).accessibilityLabel("See all cast and crew")
                row
            }
        }
    }

    private var row: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Design.posterSpacing) {
                ForEach(people.leading) { person in
                    PersonPortrait(person: person, width: width)
                        .onAppear { seen(person, true) }
                        .onDisappear { seen(person, false) }
                }
            }
        }
        .snapsToCards(margin: Design.pageMargin, stride: width + Design.posterSpacing)
        .scrollIndicators(.hidden).appScrollEdges()
        .onScrollVisibilityChange(threshold: 0.01) { prefetch.isVisible = $0 }
        .modifier(
            CardShelfPrefetch(
                prefetch: prefetch, artwork: people.artwork,
                size: RowPictures.portrait(width: width, scale: displayScale))
        )
        .onDisappear { prefetch.reset() }
        .padding(.horizontal, -Design.pageMargin)
    }

    private func seen(_ person: PersonReference, _ visible: Bool) {
        prefetch.visibility(visible, key: "person:" + person.id, items: people.artwork)
    }
}

/// Everyone, with the cast and the crew apart.
private struct AllCastAndCrewView: View {
    let cast: [PersonReference]
    let crew: [PersonReference]
    @Environment(\.posterWidth) private var width

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                section("Cast", cast)
                section("Crew", crew)
            }
            .padding(Design.pageMargin)
        }
        .appBackground().navigationTitle("Cast & Crew").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    @ViewBuilder private func section(_ title: String, _ people: [PersonReference]) -> some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).sectionHeading().accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Design.columns(posterWidth: width), spacing: 24) {
                    ForEach(people) { PersonPortrait(person: $0, width: width, wraps: true) }
                }
            }
        }
    }
}

/// A round portrait with a name and a role centred under it, which opens the person's page.
private struct PersonPortrait: View {
    let person: PersonReference
    let width: CGFloat
    /// In a grid there is room for long names and roles.
    var wraps = false

    var body: some View {
        NavigationLink {
            PersonView(person: person)
        } label: {
            PersonPortraitLabel(person: person, width: width, wraps: wraps)
        }
        .buttonStyle(.card).pointerLift()
        .accessibilityElement(children: .combine).accessibilityHint("Opens their movies and shows")
    }
}

/// The portrait itself, also in the player's Cast section.
struct PersonPortraitLabel: View {
    let person: PersonReference
    let width: CGFloat
    var wraps = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 3) {
            CachedArtworkImage(
                url: person.portraitURL,
                decodeSize: RowPictures.portrait(width: width, scale: displayScale)
            ) { phase in
                if let image = phase.image {
                    image.resizable()
                } else {
                    Circle().fill(Design.surface)
                }
            }
            .frame(width: width, height: width).padding(.bottom, 5)
            Text(person.name).font(.footnote).foregroundStyle(.primary)
            if let roles = person.roles {
                Text(roles).font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(wraps ? 2 : 1).minimumScaleFactor(wraps ? 1 : 0.85).multilineTextAlignment(.center)
        // As in the TV app, names under pictures only grow at the accessibility text sizes.
        .dynamicTypeSize(textSize.isAccessibilitySize ? textSize : min(textSize, .large))
        .frame(width: width).contentShape(Rectangle())
    }
}

/// A cast row's shape while the title's people load.
struct SkeletonPeopleRow: View {
    @Environment(\.posterWidth) private var width

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(Design.skeleton).frame(width: 90, height: 20).padding(.vertical, 6)
            HStack(alignment: .top, spacing: Design.posterSpacing) {
                ForEach(0..<12, id: \.self) { _ in
                    VStack(spacing: 7) {
                        Circle().fill(Design.skeleton).frame(width: width, height: width)
                        Capsule().fill(Design.skeleton).frame(width: 78, height: 11)
                        Capsule().fill(Design.skeleton).frame(width: 54, height: 9)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
        }
        .skeletonPulse()
        .accessibilityElement().accessibilityLabel("Loading")
    }
}
