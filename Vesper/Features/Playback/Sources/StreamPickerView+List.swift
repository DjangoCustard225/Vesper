import SwiftUI
import VesperCore

/// The list of sources, and everything it says while and after looking for them.
extension StreamPickerView {
    /// What the list shows, worked out once per update.
    private struct Contents {
        let options: [StreamOption]
        /// Those matching the search.
        let visible: [StreamOption]
        let failures: [String]
        let releases: [NZBRelease]
        /// Downloads there already are of this movie or episode.
        let saved: [DownloadRecord]
    }

    private var contents: Contents {
        let releases = indexerReleases
        let result = StreamResults(
            options: model.result.options + releases.map(\.streamOption), failures: model.result.failures)
        let options = intent == .download ? result.options.filter(downloadable) : result.options
        return Contents(
            options: options, visible: Self.matching(options, query: query), failures: result.failures,
            releases: releases,
            saved: store.downloads.records.filter {
                $0.videoID == video.id && $0.media.isSameTitle(as: media)
            })
    }

    var sources: some View {
        let contents = contents
        return SourceResultsScrollView {
            heading
            if let resumeNote {
                Label(resumeNote, systemImage: "info.circle").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10)
            }
            if !contents.options.isEmpty || !query.isEmpty { SourceSearchField(query: $query) }
            progress
            indexerProblems(contents)
            emptyNotes(contents)
            if !contents.visible.isEmpty {
                Text(intent == .download ? "Choose a Version" : "Available Sources").font(.headline)
                    .padding(.horizontal, 2).padding(.top, 12).padding(.bottom, 4)
                ForEach(contents.visible) { option in
                    card(option, saved: contents.saved)
                }
            }
            if !contents.failures.isEmpty {
                Text("Unavailable Add-ons").font(.headline).padding(.top, 12)
                ForEach(contents.failures, id: \.self) { ErrorNotice(message: $0) }
                Button("Try Again") { Task { await load() } }.buttonStyle(.glass)
            }
            if model.result.unplayable > 0 {
                let count = model.result.unplayable
                Text(
                    "\(count) \(count == 1 ? "source" : "sources") left out, as Vesper can’t play that kind."
                )
                .font(.footnote).foregroundStyle(.secondary).padding(.top, 12)
            }
        }
        // The first ones found fade in together, and move up as the progress above them goes.
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: contents.visible.isEmpty)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: loading)
        // A new episode owns a new source-list offset and scroll-effect state.
        // Keep the player presenter outside this identity so a handoff cannot recreate it.
        .id(video.id)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(media.name).font(.title3.bold())
            if let title = video.title { Text(title).font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
    }

    @ViewBuilder private var progress: some View {
        if model.loading {
            ProgressView("Finding sources…").frame(maxWidth: .infinity).padding(.vertical, 30)
        }
        if indexer.loading || packs.loading {
            ProgressView("Searching NZBFinder…").frame(maxWidth: .infinity).padding(.vertical, 16)
        }
    }

    @ViewBuilder private func indexerProblems(_ contents: Contents) -> some View {
        if let error = indexer.error ?? packs.error {
            ErrorNotice(message: "NZBFinder: " + error)
            Button("Try NZBFinder Again") { Task { await retryNZBFinder() } }.buttonStyle(.glass)
        } else if indexer.hasSearched, !indexer.loading, !packs.loading, contents.releases.isEmpty {
            Text("NZBFinder found no matching releases.").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func emptyNotes(_ contents: Contents) -> some View {
        let hasProblems = indexer.error != nil || packs.error != nil || !contents.failures.isEmpty
        if !loading, contents.options.isEmpty, !hasProblems {
            VStack(spacing: 12) {
                ContentUnavailableView(
                    intent == .download ? "No downloadable sources" : "No sources found",
                    systemImage: "play.slash",
                    description: Text(
                        nzbfinder.enabled
                            ? "No matching releases were returned for this movie or episode."
                            : "Add a source in Settings → Sources."))
                Button("Try Again") {
                    Task {
                        async let addons: Void = load()
                        async let nzb: Void = loadNZBFinder(refresh: true)
                        _ = await (addons, nzb)
                    }
                }
                .buttonStyle(.glass).frame(maxWidth: .infinity)
            }
        }
        if !contents.options.isEmpty, contents.visible.isEmpty {
            Text("No sources match “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 24)
        }
    }

    private func card(_ option: StreamOption, saved: [DownloadRecord]) -> some View {
        SourceResultCard(
            option: option,
            action: { if intent == .download { download(option) } else { play(option) } },
            isDownloadMode: intent == .download,
            isInDownloads: saved.contains {
                StreamPolicy.refreshedMatch(for: $0.source, in: [option.source]) != nil
            }
        )
        .disabled(launching)
        .contextMenu { menu(option) }
        .modifier(SourceCardScrollEffect())
        .onScrollVisibilityChange(threshold: 0.1) { visible in
            if visible { loadMore(after: option) }
        }
    }

    @ViewBuilder private func menu(_ option: StreamOption) -> some View {
        Button("Show Full Name", systemImage: "text.alignleft") {
            fullName = FullName(value: option.displayName)
        }
        if downloadable(option) {
            Button("Download", systemImage: "arrow.down.circle") { download(option) }
        }
        if intent == .playback {
            // Other apps can't play from Usenet.
            ForEach(store.availablePlayers.filter { option.source.nzbUrl == nil || $0.isInternal }) {
                player in
                Button("Play in \(player.title)", systemImage: "play") { play(option, player: player) }
            }
        }
    }

    private func downloadable(_ option: StreamOption) -> Bool {
        let live = media.type == "tv" || media.behaviorHints?.isLive == true
        return DownloadPolicy.supportsUsenet(option.source, live: live)
            || (try? DownloadPolicy.url(for: option.source, live: live)) != nil
    }

    /// Sources whose name, details or add-on contain every word typed in the search field.
    private static func matching(_ options: [StreamOption], query: String) -> [StreamOption] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return options }
        return options.filter { option in
            let text = [
                option.displayName, option.source.label,
                option.source.description ?? option.source.title ?? "",
                option.addonName,
            ].joined(separator: " ")
            return terms.allSatisfy {
                text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }
}
