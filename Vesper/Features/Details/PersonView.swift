import SwiftUI
import VesperCore

/// Someone from a title's cast or crew.
struct PersonReference: Identifiable, Hashable {
    let id: String
    /// TheTVDB's or TMDB's number, whichever listed them.
    let sourceID: Int
    let tmdbID: Int?
    let website: URL
    let name: String
    /// Their character, or their jobs.
    let roles: String?
    let portraitURL: URL
}

extension PersonReference {
    /// Nil for someone without a portrait.
    init?(_ person: some MetadataPerson, name: String, roles: String?, portrait: String?) {
        // TMDB's small portraits are half as sharp as a phone's screen, and the next size up is still light.
        guard
            let portrait = portrait.map({
                $0.replacingOccurrences(of: "image.tmdb.org/t/p/w185/", with: "image.tmdb.org/t/p/h632/")
            }).flatMap(ArtworkURL.http)
        else { return nil }
        self.init(
            id: person.reference.key, sourceID: person.id, tmdbID: person.tmdbID, website: person.website,
            name: name, roles: roles?.isEmpty == false ? roles : nil, portraitURL: portrait)
    }
}

/// Someone's page: who they are, then as in Apple's TV app, rows of what they were in and what they made.
struct PersonView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let person: PersonReference
    @State private var model = PersonFilmographyController()
    /// Someone from TheTVDB is looked up on TMDB first.
    @State private var tmdbID: Int?
    @State private var searched = false
    @State private var credentialRevision: UUID?
    @State private var retryID = UUID()
    @State private var profile: PersonProfile?
    @State private var profileSettled = false
    @State private var showsTitle = false

    private var loadingProfile: Bool {
        profile == nil && !profileSettled && (tmdbID != nil || !searched)
    }

    private var requestKey: String {
        "\(person.id):\(store.metadataConfigurationRevision):\(retryID):"
            + store.metadataRevision(for: [tmdbID.flatMap(store.filmographyCacheID)])
    }

    var body: some View {
        ScrollView {
            // Not lazy, as on a title page: a few rows, kept rather than built again on the way back.
            VStack(alignment: .leading, spacing: 32) {
                PersonHeader(person: person, profile: profile, isLoading: loadingProfile)
                    .padding(.horizontal, Design.pageMargin)
                LoadingSwap(
                    isLoading: model.value == nil && model.error == nil && (tmdbID != nil || !searched)
                ) {
                    VStack(alignment: .leading, spacing: 32) {
                        if let rows = model.value?.rows {
                            ForEach(rows) { PersonShelf(row: $0) }
                        } else if let error = model.error {
                            ErrorNotice(message: error) { retryID = UUID() }
                                .padding(.horizontal, Design.pageMargin)
                        }
                    }
                } placeholder: {
                    VStack(alignment: .leading, spacing: 32) {
                        ForEach(0..<2, id: \.self) { _ in
                            SkeletonShelf(horizontalPadding: Design.pageMargin)
                        }
                    }
                }
            }
            .padding(.top, 12).padding(.bottom, 32)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > PersonHeader.nameDepth
        } action: { _, passed in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsTitle = passed }
        }
        .appBackground().measuresScrolling("Person")
        .scrolledTitle(person.name, isShown: showsTitle)
        .toolbar(.visible, for: .navigationBar)
        .task(id: requestKey) { await load() }
        .task(id: "\(tmdbID ?? 0):\(store.metadataConfigurationRevision)") {
            guard let tmdbID else { return }
            // Details are a bonus: the titles stay usable when they fail.
            let found = try? await store.personProfile(personID: tmdbID)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
                if let found { profile = found }
                profileSettled = true
            }
        }
    }

    private func load() async {
        if credentialRevision != store.tmdbRevision {
            model.clear()
            credentialRevision = store.tmdbRevision
        }
        if tmdbID == nil {
            var found = person.tmdbID
            if found == nil { found = try? await store.tmdbPersonID(person.sourceID) }
            guard !Task.isCancelled else { return }
            tmdbID = found
            searched = true
        }
        guard let tmdbID else { return }
        await model.load { try await store.filmography(personID: tmdbID) }
    }
}

private struct PersonShelf: View {
    let row: PersonRow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                PersonTitlesView(row: row)
            } label: {
                CatalogHeading(title: row.title)
            }
            .buttonStyle(.card).accessibilityLabel("See all \(row.title)")
            .padding(.horizontal, Design.pageMargin)
            PosterShelf(items: Array(row.items().prefix(20)), horizontalPadding: Design.pageMargin)
        }
    }
}

/// Everything in one of someone's rows.
private struct PersonTitlesView: View {
    let row: PersonRow
    @State private var sort = FilmographySort.popularity

    var body: some View {
        ScrollView {
            MediaGrid(items: row.items(sort: sort)).equatable()
                .padding(Design.pageMargin).frame(maxWidth: .infinity)
        }
        .appBackground().navigationTitle(row.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(FilmographySort.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .labelStyle(.iconOnly).accessibilityValue(sort.title)
            }
        }
    }
}
