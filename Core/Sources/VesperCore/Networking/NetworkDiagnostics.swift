import Foundation

public enum NetworkOperation: String, Codable, Sendable {
    case tmdb, tvdb, trakt, manifest, catalog, metadata, streams, artwork
    case indexer
    case introSegments
    case subdl, simkl
    case ratings
    case usenetStream, playbackStart
    case scrolling
    case traktScrobbleStart, traktScrobblePause, traktScrobbleStop

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .metadata
    }

    var responseByteLimit: Int {
        switch self {
        case .artwork: 30 * 1024 * 1024
        case .tmdb: 7_999_999
        default: 12_000_000
        }
    }
}

public enum DiagnosticOutcome: String, Codable, Sendable { case success, http, timeout, offline, network }
public enum ArtworkStage: String, Codable, Sendable {
    case downloadQueue, preparationQueue, preparation
}

public struct ArtworkTimer: Sendable {
    private let started = ProcessInfo.processInfo.systemUptime
    public init() {}
    public var milliseconds: Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
    }
}

public struct DiagnosticEvent: Codable, Sendable {
    public let date: Date
    public let operation: NetworkOperation
    public let attempt: Int
    public let milliseconds: Int
    public let status: Int?
    public let outcome: DiagnosticOutcome
    public var artworkStage: ArtworkStage? = nil
    public var isPrefetch: Bool? = nil
    public var usenet: UsenetStreamDiagnostics? = nil
    public var start: PlaybackStartDiagnostics? = nil
    public var scroll: ScrollDiagnostics? = nil
}

/// How smoothly one screen scrolled. The screen's kind only, never what was on it.
public struct ScrollDiagnostics: Codable, Sendable, Equatable {
    public let screen: String
    public private(set) var seconds: Double = 0
    public private(set) var frames = 0
    /// Refreshes of the display that passed without a new frame.
    public private(set) var missedFrames = 0
    public private(set) var worstDelayMilliseconds: Double = 0
    /// Delay for each second of scrolling. Under 5 looks smooth; over 10 can be seen.
    public private(set) var delayPerSecond: Double = 0
    private var delay: Double = 0

    private enum CodingKeys: String, CodingKey {
        case screen, seconds, frames, missedFrames, worstDelayMilliseconds, delayPerSecond
    }

    public init(screen: String) { self.screen = screen }

    /// Counts a frame that came `interval` seconds after the last, on a display due one every `expected`.
    public mutating func add(interval: Double, expected: Double) {
        guard interval > 0, expected > 0 else { return }
        frames += 1
        seconds += interval
        let late = interval - expected
        // Timestamps wander a little; half a frame late is one the eye missed.
        if late > expected / 2 {
            missedFrames += Int((late / expected).rounded())
            delay += late * 1000
            worstDelayMilliseconds = max(worstDelayMilliseconds, (late * 1000).rounded())
        }
        delayPerSecond = (delay / seconds * 10).rounded() / 10
    }
}

/// How long the player took to reach each step of opening a video, in milliseconds from the start.
public struct PlaybackStartDiagnostics: Codable, Sendable, Equatable {
    /// The server answered.
    public var connected: Int?
    /// The tracks and length are known.
    public var probed: Int?
    /// The player has its first part of the video.
    public var prepared: Int?
    /// The first picture is on screen.
    public var firstFrame: Int?

    public init(connected: Int? = nil, probed: Int? = nil, prepared: Int? = nil, firstFrame: Int? = nil) {
        self.connected = connected
        self.probed = probed
        self.prepared = prepared
        self.firstFrame = firstFrame
    }
}

/// One Usenet playback session's performance. Counts and timings only, never titles or hosts.
public struct UsenetStreamDiagnostics: Codable, Sendable, Equatable {
    /// From opening the video to the player's first completed read.
    public var firstReadMilliseconds: Int?
    public var articles: Int
    public var megabytes: Double
    public var averageArticleMilliseconds: Int
    /// Slow articles requested again on another connection, and how often that copy won.
    public var hedges: Int
    public var hedgeWins: Int
    /// Player reads that waited over a second.
    public var slowReads: Int
    /// Articles moved from memory to disk.
    public var spilled: Int
    /// Connections the provider allowed, after any automatic reduction.
    public var connections: Int
    public var playbackMegabitsPerSecond: Double?

    public init(
        firstReadMilliseconds: Int?, articles: Int, megabytes: Double, averageArticleMilliseconds: Int,
        hedges: Int, hedgeWins: Int, slowReads: Int, spilled: Int, connections: Int,
        playbackMegabitsPerSecond: Double?
    ) {
        self.firstReadMilliseconds = firstReadMilliseconds
        self.articles = articles
        self.megabytes = megabytes
        self.averageArticleMilliseconds = averageArticleMilliseconds
        self.hedges = hedges
        self.hedgeWins = hedgeWins
        self.slowReads = slowReads
        self.spilled = spilled
        self.connections = connections
        self.playbackMegabitsPerSecond = playbackMegabitsPerSecond
    }
}

/// Deliberately accepts no URLs, headers, response bodies, or arbitrary error text.
public actor DiagnosticRecorder {
    public static let shared = DiagnosticRecorder(
        directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "VesperDiagnostics"))
    private let directory: URL?
    private var events: [DiagnosticEvent] = []
    private let flushInterval: Duration
    private let batchSize: Int
    private var unsaved = 0
    private var flushTask: Task<Void, Never>?

    public init(directory: URL? = nil, flushInterval: Duration = .seconds(1), batchSize: Int = 20) {
        self.directory = directory
        self.flushInterval = flushInterval
        self.batchSize = max(1, batchSize)
        if let directory,
            let data = try? PersistenceIO.read(
                directory.appending(path: "requests.json"), maximumBytes: 128 * 1024),
            let saved = try? JSONDecoder().decode([DiagnosticEvent].self, from: data)
        {
            events = Array(saved.suffix(200))
        }
    }

    public func record(_ event: DiagnosticEvent) {
        events.append(event)
        if events.count > 200 { events.removeFirst(events.count - 200) }
        guard directory != nil else { return }
        unsaved += 1
        if unsaved >= batchSize {
            flush()
        } else if flushTask == nil {
            let interval = flushInterval
            flushTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: interval)
                    try Task.checkCancellation()
                } catch { return }
                await self?.flush()
            }
        }
    }

    public func recordArtwork(_ stage: ArtworkStage, milliseconds: Int, priority: ArtworkPriority) {
        record(
            DiagnosticEvent(
                date: Date(), operation: .artwork, attempt: 0,
                milliseconds: max(0, milliseconds), status: nil, outcome: .success,
                artworkStage: stage, isPrefetch: priority == .prefetch))
    }

    public func recordStart(_ steps: PlaybackStartDiagnostics) {
        var event = DiagnosticEvent(
            date: Date(), operation: .playbackStart, attempt: 0, milliseconds: steps.firstFrame ?? 0,
            status: nil, outcome: .success)
        event.start = steps
        record(event)
    }

    public func recordScroll(_ summary: ScrollDiagnostics) {
        var event = DiagnosticEvent(
            date: Date(), operation: .scrolling, attempt: 0, milliseconds: Int(summary.seconds * 1000),
            status: nil, outcome: .success)
        event.scroll = summary
        record(event)
    }

    public func recordUsenet(_ summary: UsenetStreamDiagnostics, milliseconds: Int) {
        var event = DiagnosticEvent(
            date: Date(), operation: .usenetStream, attempt: 0, milliseconds: max(0, milliseconds),
            status: nil, outcome: .success)
        event.usenet = summary
        record(event)
    }

    public func flush() {
        flushTask?.cancel()
        flushTask = nil
        guard unsaved > 0 else { return }
        guard let directory, let data = try? JSONEncoder().encode(events) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try PersistenceIO.write(data, directory.appending(path: "requests.json"))
            unsaved = 0
        } catch {
            // Diagnostics must not interrupt browsing; retry on the next batch or flush.
        }
    }

    public func export() throws -> Data {
        flush()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(events)
    }
}
