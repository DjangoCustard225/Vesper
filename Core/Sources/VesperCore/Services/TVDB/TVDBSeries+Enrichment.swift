import Foundation

/// Turns TheTVDB's details of a series into Vesper's own.
extension TVDBSeries {
    /// `artworkTypes` says which kind of picture each type number in `artworks` stands for.
    func enrichment(artworkTypes: [TVDBNamedRecord]) -> MetadataEnrichment {
        let (cast, crew) = people()
        let textlessPosters = pictures("poster", types: artworkTypes)
            .filter { $0.includesText == false }.sorted(by: Self.isBetter)
            .compactMap { TVDBImage.url($0.image) }
        func best(_ kind: String) -> String? {
            pictures(kind, types: artworkTypes).sorted(by: Self.isPreferred).lazy
                .compactMap { TVDBImage.url($0.image) }.first
        }
        return MetadataEnrichment(
            id: id, mediaType: "tv", overview: englishOverview, tagline: nil,
            posterURL: best("poster") ?? TVDBImage.url(image), textlessPosterURL: textlessPosters.first,
            backdropURL: best("background"), titleLogoURL: best("clearlogo"),
            releaseYear: firstAired?.nonempty.map { String($0.prefix(4)) },
            runtimeMinutes: averageRuntime.flatMap { $0 > 0 ? $0 : nil },
            genres: (genres ?? []).compactMap(\.name), cast: Array(cast.prefix(40)),
            directors: crew.filter { $0.jobs.contains("Director") }.map(\.name), directorPeople: [],
            crew: Array(crew.prefix(40)), creators: [], rating: nil, voteCount: nil, imdbID: imdbID,
            seasons: seasonNumbers, provider: .tvdb, linkedTMDBID: remoteIds?.compactMap(\.tmdbID).first,
            otherTextlessPosterURLs: Array(textlessPosters.dropFirst()))
    }

    private var englishOverview: String? {
        let english = translations?.overviewTranslations?.first { $0.language == "eng" }
        return english?.overview?.nonempty ?? overview?.nonempty
    }

    private var imdbID: String? {
        remoteIds?.first { $0.sourceName?.lowercased() == "imdb" }
            .flatMap { MediaIdentity.validIMDb($0.id) }
    }

    /// TheTVDB also numbers seasons by DVD or absolute order, which don't match other services.
    private var seasonNumbers: [Int] {
        let official = (seasons ?? []).filter { $0.type?.typeIsOfficial == true }
        return Set(official.compactMap(\.number).filter { $0 >= 0 }).sorted()
    }

    // MARK: - Pictures

    private func pictures(_ kind: String, types: [TVDBNamedRecord]) -> [TVDBArtwork] {
        let wanted = types.filter {
            $0.recordType?.lowercased() == "series" && $0.name?.lowercased().contains(kind) == true
        }
        let ids = Set(wanted.compactMap(\.id))
        return (artworks ?? []).filter { ids.contains($0.type ?? -1) }
    }

    /// English ones first, then those without a language, then the rest.
    private static func isPreferred(_ first: TVDBArtwork, over second: TVDBArtwork) -> Bool {
        func rank(_ artwork: TVDBArtwork) -> Int {
            switch artwork.language {
            case "eng": 0
            case nil, "": 1
            default: 2
            }
        }
        let firstRank = rank(first), secondRank = rank(second)
        return firstRank == secondRank ? isBetter(first, than: second) : firstRank < secondRank
    }

    private static func isBetter(_ first: TVDBArtwork, than second: TVDBArtwork) -> Bool {
        if first.score != second.score { return (first.score ?? 0) > (second.score ?? 0) }
        return (first.width ?? 0) > (second.width ?? 0)
    }

    // MARK: - People

    /// People with a portrait, in TheTVDB's order, each once. A crew member's jobs are put together.
    private func people() -> (cast: [CastMember], crew: [CrewMember]) {
        var cast: [CastMember] = [], crew: [CrewMember] = []
        for person in (characters ?? []).sorted(by: { ($0.sort ?? Int.max) < ($1.sort ?? Int.max) }) {
            guard let id = person.peopleId, id > 0, let name = person.personName?.nonempty,
                let portrait = TVDBImage.url(person.personImgURL)
            else { continue }
            let role = person.peopleType?.nonempty ?? "Actor"
            if ["actor", "guest star"].contains(role.lowercased()) {
                guard !cast.contains(where: { $0.id == id }) else { continue }
                cast.append(
                    CastMember(
                        id: id, name: name, character: person.name?.nonempty, portraitURL: portrait,
                        provider: .tvdb))
                continue
            }
            let index = crew.firstIndex { $0.id == id }
            let jobs = index.map { crew[$0].jobs } ?? []
            guard !jobs.contains(role) else { continue }
            let member = CrewMember(
                id: id, name: name, jobs: jobs + [role], portraitURL: portrait, provider: .tvdb)
            if let index { crew[index] = member } else { crew.append(member) }
        }
        return (cast, crew)
    }
}
