import SwiftUI
import VesperCore

struct PeoplePortraitsView: View {
    private struct Person: Identifiable {
        let id: String
        let sourceID: Int
        let tmdbID: Int?
        let website: URL
        let name: String
        let subtitle: String?
        let portraitURL: URL
    }
    private let people: [Person]
    private let nameLineLimit: Int
    private let isCrew: Bool
    /// The full-page list opened from the section's chevron, instead of the horizontal row.
    private var showsGrid = false
    @State private var selectedPerson: Person?
    @State private var pendingTitle: MediaItem?
    @State private var selectedTitle: MediaItem?
    @State private var failedPortraitURLs: Set<URL> = []
    let title: String
    /// Opens a title chosen from someone's filmography. The row sits in the title page's lazy stack,
    /// where a navigation destination can't be declared, so the page that owns the row pushes it.
    private let openTitle: ((MediaItem) -> Void)?

    init(people: [CastMember], title: String, openTitle: ((MediaItem) -> Void)? = nil) {
        self.title = title
        self.nameLineLimit = 2
        self.isCrew = false
        self.openTitle = openTitle
        self.people = people.compactMap { person in
            guard let portrait = person.portraitURL.flatMap({ try? AddonURL.http($0) }) else { return nil }
            return Person(
                id: person.reference.key, sourceID: person.id, tmdbID: person.tmdbID, website: person.website,
                name: person.name, subtitle: person.character, portraitURL: portrait)
        }
    }

    init(crew: [CrewMember], title: String = "Crew", openTitle: ((MediaItem) -> Void)? = nil) {
        self.title = title
        self.nameLineLimit = 2
        self.isCrew = true
        self.openTitle = openTitle
        self.people = crew.compactMap { person in
            guard let portrait = person.portraitURL.flatMap({ try? AddonURL.http($0) }) else { return nil }
            return Person(
                id: person.reference.key, sourceID: person.id, tmdbID: person.tmdbID, website: person.website,
                name: person.name,
                subtitle: person.jobs.isEmpty ? nil : person.jobs.joined(separator: " · "),
                portraitURL: portrait)
        }
    }

    private init(copying source: PeoplePortraitsView) {
        title = source.title
        people = source.people
        nameLineLimit = source.nameLineLimit
        isCrew = source.isCrew
        showsGrid = true
        // The full list is its own page, outside any lazy stack, so it pushes titles itself.
        openTitle = nil
    }

    private var visiblePeople: [Person] { people.filter { !failedPortraitURLs.contains($0.portraitURL) } }

    var body: some View {
        if !visiblePeople.isEmpty {
            if openTitle == nil {
                presentingPortraits.navigationDestination(item: $selectedTitle) { DetailView(item: $0) }
            } else {
                presentingPortraits
            }
        }
    }

    private var presentingPortraits: some View {
        portraits
            .sheet(item: $selectedPerson, onDismiss: openSelectedTitle) { person in
                if isCrew {
                    CrewDetailsSheet(person: person)
                        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                } else if let id = person.tmdbID {
                    ActorFilmographySheet(
                        personID: id, name: person.name, portraitURL: person.portraitURL
                    ) { item in
                        guard selectedPerson != nil else { return }
                        pendingTitle = item
                        selectedPerson = nil
                    }.presentationDetents([.large]).presentationDragIndicator(.visible)
                } else {
                    TVDBActorSheet(person: person) { item in
                        guard selectedPerson != nil else { return }
                        pendingTitle = item
                        selectedPerson = nil
                    }.presentationDetents([.large]).presentationDragIndicator(.visible)
                }
            }
    }

    @ViewBuilder private var portraits: some View {
        if showsGrid { grid } else { row }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 110), spacing: 18, alignment: .top)],
                alignment: .leading,
                spacing: 24
            ) {
                ForEach(visiblePeople) { person in personButton(person) }
            }.padding(20).frame(maxWidth: 1100).frame(maxWidth: .infinity)
        }
        .appBackground().navigationTitle(title).toolbar(.visible, for: .navigationBar)
    }

    private func personButton(_ person: Person) -> some View {
        Button {
            selectedPerson = person
        } label: {
            portraitCard(person)
        }
        .accessibilityHint(isCrew ? "Opens crew roles" : "Opens movies and shows featuring this actor")
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                PeoplePortraitsView(copying: self)
            } label: {
                CatalogHeading(title: title)
            }
            .buttonStyle(.plain).accessibilityHint("Shows everyone in \(title)")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(visiblePeople) { person in personButton(person).shelfScrollMotion() }
                }.scrollTargetLayout()
            }.snapsToCards(margin: 24, stride: 110 + 18).scrollIndicators(.hidden).appScrollEdges().padding(
                .horizontal, -24)
        }
    }

    private func openSelectedTitle() {
        guard let pendingTitle else { return }
        self.pendingTitle = nil
        if let openTitle { openTitle(pendingTitle) } else { selectedTitle = pendingTitle }
    }

    private func portraitCard(_ person: Person) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            CachedArtworkImage(url: person.portraitURL) { phase in
                Group {
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Circle().fill(Design.surface)
                    }
                }.onChange(of: phase.error != nil) { _, failed in
                    if failed { failedPortraitURLs.insert(person.portraitURL) }
                }
            }.frame(width: 100, height: 100).clipShape(Circle()).accessibilityHidden(true)
            // Names wrap rather than cut off, and every name keeps two lines' space so the roles
            // beneath line up along the row.
            Text(person.name).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                .lineLimit(nameLineLimit, reservesSpace: !showsGrid).truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
            if !isCrew, let subtitle = person.subtitle {
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(width: 110, alignment: .topLeading).contentShape(Rectangle())
    }

    private struct TVDBActorSheet: View {
        @Environment(AppStore.self) private var store
        let person: Person
        let select: (MediaItem) -> Void
        @State private var tmdbID: Int?

        var body: some View {
            Group {
                if let tmdbID {
                    ActorFilmographySheet(
                        personID: tmdbID, name: person.name,
                        portraitURL: person.portraitURL, onSelect: select)
                } else {
                    CrewDetailsSheet(person: person, title: "Cast")
                }
            }.task(id: person.id + store.metadataConfigurationRevision) {
                tmdbID = try? await store.tmdbPersonID(person.sourceID)
            }
        }
    }

    private struct CrewDetailsSheet: View {
        @Environment(\.dismiss) private var dismiss
        let person: Person
        var title = "Crew"

        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 20) {
                        CachedArtworkImage(url: person.portraitURL) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                Circle().fill(Design.surface)
                            }
                        }.frame(width: 144, height: 144).clipShape(Circle()).accessibilityHidden(true)
                        Text(person.name).font(.title2.bold())
                        if let roles = person.subtitle {
                            Text(roles).font(.body).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Link("View profile", destination: person.website)
                    }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(24)
                }.appScrollEdges().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
                    }
            }.fontDesign(.default)
        }
    }
}

/// A cast row's shape while the title's people load.
struct SkeletonPeopleRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(Design.skeleton).frame(width: 90, height: 20).padding(.vertical, 6)
            HStack(alignment: .top, spacing: 18) {
                ForEach(0..<6, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 9) {
                        Circle().fill(Design.skeleton).frame(width: 100, height: 100)
                        Capsule().fill(Design.skeleton).frame(width: 84, height: 11)
                        Capsule().fill(Design.skeleton).frame(width: 60, height: 9)
                    }.frame(width: 110, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).clipped()
        }
        .skeletonPulse()
        .accessibilityElement().accessibilityLabel("Loading")
    }
}
