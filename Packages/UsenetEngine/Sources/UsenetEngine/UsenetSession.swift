import Foundation

/// How a streaming session performed, for diagnostics.
public struct UsenetStreamingStatistics: Sendable, Equatable {
    public var cache: ArticleCacheStatistics
    /// Player reads that waited more than a second for articles.
    public var slowReads: Int
    /// The read-ahead window in use, sized from the measured playback rate.
    public var readAhead: Int
    /// Bytes per second the player has been consuming, once measured.
    public var playbackRate: Double?
    /// From `warmUp` (the video opening) to the player's first completed read.
    public var firstRead: Duration?
}

/// One release being streamed. `UsenetSession+Catalog.swift` works out which videos are in it, and the
/// functions here read their bytes, downloading articles as they are needed.
public actor UsenetSession {
    let manifest: NZBManifest
    private let cache: ArticleCache
    private let cacheLimit: Int
    /// By file ID.
    let readers: [Int: NZBFileReader]
    var stopped = false
    /// The keys for each password being tried, kept until the session stops.
    var keyStores: [RARKeyStore] = []
    /// Recent playback reads (time, bytes), to estimate the video's bitrate.
    private var consumption: [(ContinuousClock.Instant, Int)] = []
    private var slowReads = 0
    private var openedAt: ContinuousClock.Instant?
    private var firstRead: Duration?
    private let clock = ContinuousClock()
    public init(
        manifest: NZBManifest, source: any ArticleSource, cacheDirectory: URL,
        cacheLimit: Int = 512 * 1024 * 1024, episodeTarget: UsenetEpisodeTarget? = nil
    ) throws {
        let manifest =
            episodeTarget.map {
                NZBManifest(
                    title: manifest.title, files: manifest.filesForEpisode($0), passwords: manifest.passwords)
            } ?? manifest
        self.manifest = manifest
        let cache = try ArticleCache(source: source, directory: cacheDirectory, limit: cacheLimit)
        self.cache = cache
        self.cacheLimit = cacheLimit
        self.readers = Dictionary(
            uniqueKeysWithValues: manifest.files.map { ($0.id, NZBFileReader(file: $0, cache: cache)) })
    }

    public func read(video: UsenetVideo, offset: Int64, count: Int, priority: ArticlePriority = .playback)
        async throws -> Data
    {
        guard priority == .playback else { return try await decodedRead(video, offset, count, priority) }
        let started = clock.now
        let data = try await decodedRead(video, offset, count, priority)
        let now = clock.now
        if started.duration(to: now) > .seconds(1) { slowReads += 1 }
        if firstRead == nil, let openedAt { firstRead = openedAt.duration(to: now) }
        consumption.append((now, data.count))
        consumption.removeAll { $0.0.duration(to: now) > .seconds(20) }
        return data
    }

    /// Bytes per second over the last 20 seconds of playback reads, once 4 seconds are measured.
    private var playbackRate: Double? {
        guard let first = consumption.first, let last = consumption.last else { return nil }
        let span = first.0.duration(to: last.0)
        guard span >= .seconds(4) else { return nil }
        let seconds = Double(span.components.seconds) + Double(span.components.attoseconds) / 1e18
        return Double(consumption.dropFirst().reduce(0) { $0 + $1.1 }) / seconds
    }

    /// About 30 seconds of video ahead, bounded so the window fits comfortably in the cache.
    private var readAhead: Int {
        let ceiling = max(16 * 1024 * 1024, min(256 * 1024 * 1024, cacheLimit / 2))
        guard let rate = playbackRate else { return min(NZBFileReader.readAheadBytes, ceiling) }
        return Int(min(Double(ceiling), max(32 * 1024 * 1024, rate * 30)))
    }

    public var statistics: UsenetStreamingStatistics {
        get async {
            UsenetStreamingStatistics(
                cache: await cache.statistics, slowReads: slowReads, readAhead: readAhead,
                playbackRate: playbackRate, firstRead: firstRead)
        }
    }

    /// Starts downloading what a player reads first: the start of the file and, for containers
    /// that keep their index at the end, the tail.
    public func warmUp(video: UsenetVideo, head: Int64 = 16 * 1024 * 1024, tail: Int64 = 8 * 1024 * 1024)
        async
    {
        guard !stopped, video.length > 0 else { return }
        openedAt = clock.now
        firstRead = nil
        let head = min(video.length, head)
        let tailStart = max(head, video.length - tail)
        for (offset, length) in [(Int64(0), head), (tailStart, video.length - tailStart)] where length > 0 {
            await prefetch(video: video, offset: offset, length: length)
        }
    }

    private func prefetch(video: UsenetVideo, offset: Int64, length: Int64) async {
        var logical: Int64 = 0
        let end = offset + length
        for extent in video.extents {
            let next = logical + extent.length
            let start = max(offset, logical), stop = min(end, next)
            if stop > start, let reader = readers[extent.fileID] {
                await reader.prefetch(offset: extent.offset + start - logical, length: stop - start)
            }
            logical = next
            if logical >= end { break }
        }
    }

    private func decodedRead(_ video: UsenetVideo, _ offset: Int64, _ count: Int, _ priority: ArticlePriority)
        async throws -> Data
    {
        guard !stopped else { throw UsenetError.cancelled }
        guard offset >= 0, count > 0, count <= 4 * 1024 * 1024, offset < video.length else {
            throw UsenetError.invalidRange
        }
        let end = min(video.length, try checkedAdd(offset, Int64(count)))
        if let cipher = video.cipher {
            let block = offset / 16 * 16, stop = (end + 15) / 16 * 16
            let start = block == 0 ? 0 : block - 16
            let bytes = try await physical(
                video: video, offset: start, count: Int(stop - start), priority: priority)
            let iv = block == 0 ? cipher.iv : Data(bytes.prefix(16))
            let encrypted = block == 0 ? bytes : Data(bytes.dropFirst(16))
            let decoded = try cipher.decrypt(encrypted, iv: iv)
            return decoded.subdata(in: Int(offset - block)..<Int(end - block))
        }
        return try await physical(video: video, offset: offset, count: Int(end - offset), priority: priority)
    }

    private func physical(video: UsenetVideo, offset: Int64, count: Int, priority: ArticlePriority)
        async throws -> Data
    {
        let end = try checkedAdd(offset, Int64(count))
        let ahead = readAhead
        var logical: Int64 = 0, result = Data()
        for (position, extent) in video.extents.enumerated() {
            try Task.checkCancellation()
            let next = try checkedAdd(logical, extent.length)
            let start = max(offset, logical), stop = min(end, next)
            if stop > start {
                guard let reader = readers[extent.fileID] else { throw UsenetError.corrupt }
                var cursor = start
                while cursor < stop {
                    let amount = Int(min(4 * 1024 * 1024, stop - cursor))
                    let data = try await reader.read(
                        offset: extent.offset + cursor - logical, count: amount, priority: priority,
                        readAhead: ahead)
                    guard data.count == amount else { throw UsenetError.missingArticle }
                    result.append(data)
                    cursor += Int64(amount)
                }
                // Near the end of one RAR volume, carry the read-ahead into the next so playback
                // does not stall at the boundary.
                let remaining = next - stop
                if priority == .playback, remaining < Int64(ahead), position + 1 < video.extents.count {
                    let following = video.extents[position + 1]
                    if let nextReader = readers[following.fileID] {
                        await nextReader.prefetch(
                            offset: following.offset, length: min(following.length, Int64(ahead) - remaining))
                    }
                }
            }
            logical = next
            if logical >= end { break }
        }
        guard result.count == end - offset else { throw UsenetError.missingArticle }
        return result
    }

    public func stop() async {
        stopped = true
        for keys in keyStores { await keys.clear() }
        keyStores = []
        await cache.stop()
    }
}
