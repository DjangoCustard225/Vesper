import SwiftUI
import VesperCore

/// Facts about the title at the foot of its page: a label on the left, its value on the right.
struct TitleInformationSection: View {
    let media: MediaItem
    let details: MetadataEnrichment
    var ratings: TitleRatings? = nil

    private struct Fact: Identifiable {
        let label: String
        let value: String
        /// Opens when the fact is tapped.
        var url: URL? = nil
        var id: String { label }
    }

    private static let day = Date.ISO8601FormatStyle().year().month().day()
    private static let longDate = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)
    private static let score = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))

    private var facts: [Fact] {
        let info = details.information
        let series = media.type == "series"
        var facts: [Fact] = []
        func add(_ label: String, _ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                return
            }
            facts.append(Fact(label: label, value: value))
        }
        add("Tagline", details.tagline)
        add(
            series ? "First Aired" : "Released",
            info?.released.flatMap { try? Self.day.parse($0) }.map { $0.formatted(Self.longDate) })
        if let minutes = details.runtimeMinutes, minutes > 0 {
            let length = Duration.seconds(minutes * 60).formatted(
                .units(allowed: [.hours, .minutes], width: .abbreviated))
            add(series ? "Episode Length" : "Run Time", length)
        }
        add("Rated", info?.certification)
        let scores = TitleRatingLink.all(for: media, details: details, ratings: ratings)
        for link in scores { facts.append(Fact(label: link.site, value: link.score, url: link.url)) }
        // TMDB's own score stands in when no other site has one.
        if scores.isEmpty {
            add("Rating", details.rating.flatMap { $0 > 0 ? $0.formatted(Self.score) + " / 10" : nil })
        }
        add("Genres", details.genres.joined(separator: ", "))
        if let info, series {
            let seasons = info.seasonCount.map { $0 == 1 ? "1 Season" : "\($0) Seasons" }
            let episodes = info.episodeCount.map { $0 == 1 ? "1 Episode" : "\($0) Episodes" }
            add("Seasons", [seasons, episodes].compactMap { $0 }.joined(separator: ", "))
            add("Status", info.status)
            add(info.networks.count == 1 ? "Network" : "Networks", info.networks.joined(separator: ", "))
            add("Created By", details.creators.prefix(3).joined(separator: ", "))
        }
        if let info {
            add("Tags", info.keywords.joined(separator: ", "))
            if !series {
                add(info.studios.count == 1 ? "Studio" : "Studios", info.studios.joined(separator: ", "))
            }
            let regions = info.countries.compactMap { Locale.current.localizedString(forRegionCode: $0) }
            add(regions.count == 1 ? "Country" : "Countries", regions.joined(separator: ", "))
            add(
                "Language",
                info.originalLanguage.flatMap { Locale.current.localizedString(forLanguageCode: $0) })
        }
        return facts
    }

    /// Wide enough for the facts to sit in columns, as on an iPad.
    private var wide: Bool { measuredWide ?? (posterWidth > Design.posterWidth) }
    /// The window's own width says so from the start; measured, a narrow window is told apart too.
    @State private var measuredWide: Bool?
    @Environment(\.posterWidth) private var posterWidth

    var body: some View {
        let facts = facts
        if facts.count >= 2 {
            // Lazy, so the facts are built one by one as they come up, not all in one frame.
            LazyVStack(alignment: .leading, spacing: 4) {
                Text("Information").sectionHeading().accessibilityAddTraits(.isHeader)
                    .padding(.bottom, wide ? 12 : 4)
                if wide { grid(facts) } else { list(facts) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Bool.self) {
                $0.size.width >= 640
            } action: {
                if $0 != wide { measuredWide = $0 }
            }
        }
    }

    private func list(_ facts: [Fact]) -> some View {
        ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text(fact.label).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    .fixedSize()
                value(fact).font(.body).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 11)
            .overlay(alignment: .top) {
                if index > 0 {
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5)
                }
            }
            .modifier(OpensSite(url: fact.url, label: "\(fact.label), \(fact.value)"))
        }
    }

    /// The value, with a small arrow after one that opens a site.
    private func value(_ fact: Fact) -> Text {
        guard fact.url != nil else { return Text(fact.value) }
        let arrow = Text(Image(systemName: "arrow.up.right")).font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
        return Text("\(fact.value)  \(arrow)")
    }

    /// Short facts in columns, then the long ones across the width, each name above its value.
    private func grid(_ facts: [Fact]) -> some View {
        let long: Set<String> = ["Tagline", "Tags"]
        return VStack(alignment: .leading, spacing: 24) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 200), spacing: 32, alignment: .topLeading)],
                alignment: .leading, spacing: 24
            ) {
                ForEach(facts.filter { !long.contains($0.label) }) { tile($0) }
            }
            ForEach(facts.filter { long.contains($0.label) }) {
                tile($0).frame(maxWidth: 900, alignment: .leading)
            }
        }
    }

    private func tile(_ fact: Fact) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(fact.label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            value(fact).font(.body).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(OpensSite(url: fact.url, label: "\(fact.label), \(fact.value)"))
    }
}

/// Makes a fact a button when it has a page to open.
private struct OpensSite: ViewModifier {
    let url: URL?
    let label: String

    func body(content: Content) -> some View {
        if let url {
            Button {
                openPreferringApp(url)
            } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.card).accessibilityLabel(label).accessibilityAddTraits(.isLink)
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}
