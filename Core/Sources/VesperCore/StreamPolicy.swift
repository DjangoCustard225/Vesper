import Foundation

public enum StreamPolicy {
    public static func freshSource(
        _ source: StreamSource, fetchedAt: Date,
        isolation: isolated (any Actor)? = #isolation,
        fetch: () async throws -> [StreamSource]
    ) async throws -> StreamSource {
        guard needsRefresh(source, fetchedAt: fetchedAt) else { return source }
        let sources = try await fetch()
        try Task.checkCancellation()
        guard let fresh = sameFile(as: source, in: sources), isPlayable(fresh),
            !needsRefresh(fresh, fetchedAt: Date())
        else { throw PlaybackError.sourceChanged }
        return fresh
    }

    public static func identity(_ source: StreamSource) -> String {
        struct Identity: Encodable {
            let url: String?
            let external: String?
            let youtube: String?
            let nzb: String?
            let include: String?
            let hash: String?
            let file: Int?
            let request: [String: String]
            let response: [String: String]
        }
        let identity = Identity(
            url: source.url, external: source.externalUrl, youtube: source.ytId,
            nzb: source.nzbUrl, include: source.fileMustInclude,
            hash: source.infoHash?.lowercased(),
            file: source.infoHash == nil && source.nzbUrl == nil ? nil : source.fileIdx ?? -1,
            request: source.behaviorHints?.proxyHeaders?.request ?? [:],
            response: source.behaviorHints?.proxyHeaders?.response ?? [:])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return ResponseCache.fingerprint(
            String(data: (try? encoder.encode(identity)) ?? Data(), encoding: .utf8) ?? "")
    }

    public static func isPlayable(_ source: StreamSource) -> Bool {
        (try? StreamResolver.resolve(source)) != nil
    }

    public static func needsRefresh(_ source: StreamSource, fetchedAt: Date, now: Date = Date()) -> Bool {
        if now.timeIntervalSince(fetchedAt) >= 90 { return true }
        guard let raw = source.url ?? source.externalUrl ?? source.nzbUrl,
            let components = URLComponents(string: raw)
        else {
            return false
        }
        for item in components.queryItems ?? [] where ["exp", "expires"].contains(item.name.lowercased()) {
            if let value = item.value, let seconds = Double(value), seconds.isFinite, seconds > 1_000_000_000,
                seconds <= now.timeIntervalSince1970 + 15
            {
                return true
            }
        }
        for prefix in ["x-amz-", "x-goog-"] {
            let values = components.queryItems ?? []
            if let stamp = values.first(where: { $0.name.lowercased() == prefix + "date" })?.value,
                let duration = values.first(where: { $0.name.lowercased() == prefix + "expires" })?.value,
                let seconds = Double(duration), seconds.isFinite, seconds >= 0
            {
                if let date = FixedDateParser.signedURL.date(from: stamp),
                    date.addingTimeInterval(seconds) <= now.addingTimeInterval(15)
                {
                    return true
                }
            }
        }
        return false
    }

    public static func refreshedMatch(for old: StreamSource, in sources: [StreamSource]) -> StreamSource? {
        let oldIdentity = identity(old)
        if let exact = sources.first(where: { identity($0) == oldIdentity }) { return exact }
        guard let oldURL = old.url ?? old.externalUrl ?? old.nzbUrl, let key = stableURL(oldURL) else {
            return nil
        }
        let matches = sources.filter { candidate in
            guard let raw = candidate.url ?? candidate.externalUrl ?? candidate.nzbUrl, stableURL(raw) == key,
                (candidate.url != nil) == (old.url != nil), (candidate.nzbUrl != nil) == (old.nzbUrl != nil),
                candidate.fileIdx == old.fileIdx, candidate.fileMustInclude == old.fileMustInclude,
                candidate.name == old.name,
                candidate.behaviorHints?.filename == old.behaviorHints?.filename,
                candidate.behaviorHints?.videoHash == old.behaviorHints?.videoHash,
                candidate.behaviorHints?.videoSize == old.behaviorHints?.videoSize
            else { return false }
            return true
        }
        // Ambiguous results require the user to choose again; never substitute another file.
        return matches.count == 1 ? matches.first : nil
    }

    /// The same file in a newer list, even when its link was replaced outright, as debrid links are.
    /// It is then known by its filename, or else its full description, and must be the only match.
    public static func sameFile(as old: StreamSource, in sources: [StreamSource]) -> StreamSource? {
        if let match = refreshedMatch(for: old, in: sources) { return match }
        let filename = old.behaviorHints?.filename, details = old.description ?? old.title
        guard filename?.isEmpty == false || details?.isEmpty == false else { return nil }
        let matches = sources.filter {
            $0.name == old.name && $0.fileIdx == old.fileIdx
                && ($0.url != nil) == (old.url != nil) && ($0.nzbUrl != nil) == (old.nzbUrl != nil)
                && $0.behaviorHints?.filename == filename
                && $0.behaviorHints?.videoSize == old.behaviorHints?.videoSize
                && (filename?.isEmpty == false || ($0.description ?? $0.title) == details)
        }
        return matches.count == 1 ? matches.first : nil
    }

    public static func stableURL(_ raw: String) -> String? {
        guard let url = try? AddonURL.http(raw),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            ["https", "http"].contains(components.scheme ?? "")
        else { return nil }
        let expiring: Set<String> = [
            "token", "expires", "exp", "signature", "sig", "policy", "key-pair-id", "auth", "authorization",
            "hdnea", "hdnts", "jwt",
        ]
        components.queryItems = components.queryItems?.filter {
            !expiring.contains($0.name.lowercased()) && !$0.name.lowercased().hasPrefix("x-amz-")
                && !$0.name.lowercased().hasPrefix("x-goog-")
        }.sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        components.fragment = nil
        return components.string
    }
}

public enum PlaybackError: LocalizedError {
    case sourceChanged

    public var errorDescription: String? {
        "This source has changed or expired. Refresh the list and choose a source again."
    }
}
