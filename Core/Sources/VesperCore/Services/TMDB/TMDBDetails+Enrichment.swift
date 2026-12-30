import Foundation

/// Turns TMDB's details of a title into Vesper's own.
extension TMDBDetails {
    /// `type` is TMDB's: "movie" or "tv".
    func enrichment(type: String, configuration: TMDBConfiguration) -> MetadataEnrichment {
        let isSeries = type == "tv"
        let pictures = TMDBPictures(configuration: configuration)
        // For a series, TMDB counts everyone over all its seasons in the aggregate credits.
        let credits = isSeries ? aggregateCredits : credits
        let directors = directors(credits, pictures)
        let posters = pictures.textlessPosters(images?.posters)

        var value = MetadataEnrichment(
            id: id, mediaType: type, overview: overview, tagline: tagline,
            posterURL: pictures.poster(posterPath),
            textlessPosterURL: posters.first,
            backdropURL: pictures.backdrop(backdropPath),
            titleLogoURL: pictures.logo(images?.logos),
            releaseYear: (isSeries ? firstAirDate : releaseDate).flatMap(Self.year),
            runtimeMinutes: runtime ?? episodeRunTime?.first { $0 > 0 },
            genres: genres?.map(\.name) ?? [], cast: cast(credits, pictures),
            directors: Array(Set(directors.map(\.name))).sorted(), directorPeople: directors,
            crew: crew(credits, pictures), creators: createdBy?.map(\.name) ?? [],
            rating: (voteCount ?? 0) > 0 ? voteAverage : nil, voteCount: voteCount,
            imdbID: externalIds?.imdbId.flatMap(Self.imdbID), seasons: seasonNumbers)
        value.otherTextlessPosterURLs = Array(posters.dropFirst())
        value.textlessBackdropURL = pictures.textlessBackdrop(images?.backdrops)
        value.information = information(type: type)
        return value
    }

    private static func year(_ date: String) -> String? {
        let year = String(date.prefix(4))
        return year.count == 4 && Int(year) != nil ? year : nil
    }

    private static func imdbID(_ value: String) -> String? {
        value.range(of: "^tt[0-9]+$", options: .regularExpression) != nil ? value : nil
    }

    private var seasonNumbers: [Int] {
        let withEpisodes = (seasons ?? []).filter { $0.seasonNumber >= 0 && ($0.episodeCount ?? 1) > 0 }
        return Set(withEpisodes.map(\.seasonNumber)).sorted()
    }

    // MARK: - People

    private func cast(_ credits: Credits?, _ pictures: TMDBPictures) -> [CastMember] {
        var seen = Set<Int>()
        let people = (credits?.cast ?? []).filter { !$0.name.isEmpty && seen.insert($0.id).inserted }
        return people.prefix(40).map { person in
            CastMember(
                id: person.id, name: person.name, character: Self.character(of: person),
                portraitURL: pictures.portrait(person.profilePath))
        }
    }

    /// Someone's part, or all their parts over a series.
    private static func character(of person: Person) -> String? {
        if let character = person.character, !character.isEmpty { return character }
        let roles = unique((person.roles ?? []).compactMap(\.character))
        return roles.isEmpty ? nil : roles.joined(separator: ", ")
    }

    private func directors(_ credits: Credits?, _ pictures: TMDBPictures) -> [CastMember] {
        var seen = Set<Int>()
        return (credits?.crew ?? [])
            .filter { $0.isDirector && $0.id > 0 && !$0.name.isEmpty && seen.insert($0.id).inserted }
            .map { person in
                CastMember(
                    id: person.id, name: person.name, character: nil,
                    portraitURL: pictures.portrait(person.profilePath))
            }
    }

    /// Everyone behind the camera, directors first. TMDB lists someone once for each job on a movie, so
    /// their jobs are gathered under one portrait.
    private func crew(_ credits: Credits?, _ pictures: TMDBPictures) -> [CrewMember] {
        var order: [Int] = []
        var members: [Int: CrewMember] = [:]
        func add(_ person: Person, jobs: [String]) {
            let name = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard person.id > 0, !name.isEmpty else { return }
            let known = members[person.id]
            if known == nil { order.append(person.id) }
            members[person.id] = CrewMember(
                id: person.id, name: known?.name ?? name, jobs: Self.unique((known?.jobs ?? []) + jobs),
                portraitURL: known?.portraitURL ?? pictures.portrait(person.profilePath))
        }
        for person in credits?.crew ?? [] {
            add(person, jobs: [person.job].compactMap { $0 } + (person.jobs ?? []).compactMap(\.job))
        }
        for person in createdBy ?? [] { add(person, jobs: ["Creator"]) }

        let everyone = order.compactMap { members[$0] }
        let directors = everyone.filter { $0.jobs.contains("Director") }
        let others = everyone.filter { !$0.jobs.contains("Director") }
        return Array((directors + others).prefix(60))
    }

    /// The values that say something, each once, in the same order.
    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: - Information

    /// The US rating, preferring the theatrical release's.
    private var certification: String? {
        func clean(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        if let ratings = contentRatings?.results {
            return ratings.first { $0.iso31661 == "US" }.flatMap { clean($0.rating) }
        }
        let releases = releaseDates?.results?.first { $0.iso31661 == "US" }?.releaseDates ?? []
        return releases.first { $0.type == 3 }.flatMap { clean($0.certification) }
            ?? releases.lazy.compactMap { clean($0.certification) }.first
    }

    private func information(type: String) -> TitleInformation {
        func names(_ list: [Named]?) -> [String] { Self.unique((list ?? []).compactMap(\.name)) }
        let date = (type == "tv" ? firstAirDate : releaseDate).flatMap { $0.count == 10 ? $0 : nil }
        let countries =
            type == "tv" ? (originCountry ?? []) : (productionCountries ?? []).compactMap(\.iso31661)
        // Only an opening episode announces a season; the first one is the show itself.
        let premiere = nextEpisodeToAir.flatMap {
            type == "tv" && $0.episodeNumber == 1 && ($0.seasonNumber ?? 0) > 1 && $0.airDate?.count == 10
                ? $0.airDate : nil
        }
        return TitleInformation(
            released: date, certification: certification,
            studios: Array(names(productionCompanies).prefix(3)),
            networks: Array(names(networks).prefix(3)),
            originalLanguage: originalLanguage.flatMap { $0.isEmpty ? nil : $0 },
            countries: Array(countries.filter { !$0.isEmpty }.prefix(3)),
            status: type == "tv" ? status.flatMap { $0.isEmpty ? nil : $0 } : nil,
            seasonCount: type == "tv" ? numberOfSeasons.flatMap { $0 > 0 ? $0 : nil } : nil,
            episodeCount: type == "tv" ? numberOfEpisodes.flatMap { $0 > 0 ? $0 : nil } : nil,
            keywords: Array(names(keywords?.keywords ?? keywords?.results).prefix(16)),
            nextSeasonPremiere: premiere)
    }
}

/// Chooses pictures from TMDB's lists and makes their links.
private struct TMDBPictures {
    typealias Asset = TMDBDetails.Images.Asset
    let configuration: TMDBConfiguration
    private var sizes: TMDBConfiguration.Images { configuration.images }

    init(configuration: TMDBConfiguration) { self.configuration = configuration }

    func portrait(_ path: String?) -> String? {
        configuration.image(path, sizes: sizes.profileSizes, preferred: "w185")
    }

    func poster(_ path: String?) -> String? {
        configuration.image(path, sizes: sizes.posterSizes, preferred: "w500")
    }

    func backdrop(_ path: String?) -> String? {
        configuration.image(path, sizes: sizes.backdropSizes, preferred: "w1280")
    }

    /// Best first. Vesper puts the title's logo over these, so ones with the title printed on them
    /// would show it twice. TMDB gives those a language.
    func textlessPosters(_ posters: [Asset]?) -> [String] {
        let links = Self.best(Self.textless(posters)).lazy.compactMap {
            configuration.image($0.filePath, sizes: sizes.posterSizes, preferred: "original")
        }
        return Array(links.prefix(MetadataEnrichment.textlessPosterLimit))
    }

    func textlessBackdrop(_ backdrops: [Asset]?) -> String? {
        Self.best(Self.textless(backdrops)).first.flatMap { backdrop($0.filePath) }
    }

    /// The title's logo, in English if there is one. TMDB also has SVG logos, which iOS can't show.
    func logo(_ logos: [Asset]?) -> String? {
        let usable = (logos ?? []).filter { logo in
            let path = logo.filePath?.lowercased() ?? ""
            return (logo.iso6391 == "en" || logo.iso6391 == nil)
                && (path.hasSuffix(".png") || path.hasSuffix(".webp"))
        }
        let english = Self.best(usable.filter { $0.iso6391 == "en" })
        let others = Self.best(usable.filter { $0.iso6391 != "en" })
        return (english + others).lazy.compactMap {
            configuration.image(
                $0.filePath, sizes: sizes.logoSizes ?? sizes.posterSizes, preferred: "w500")
        }.first
    }

    private static func textless(_ assets: [Asset]?) -> [Asset] {
        (assets ?? []).filter { $0.iso6391?.isEmpty ?? true }
    }

    /// Highest rated first, then widest.
    private static func best(_ assets: [Asset]) -> [Asset] {
        assets.sorted {
            let first = $0.voteAverage ?? 0, second = $1.voteAverage ?? 0
            return first == second ? ($0.width ?? 0) > ($1.width ?? 0) : first > second
        }
    }
}
