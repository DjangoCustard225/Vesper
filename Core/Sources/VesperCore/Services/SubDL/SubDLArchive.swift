import Foundation

#if canImport(Compression)
import Compression
#endif

/// Takes the subtitle out of a downloaded zip, in memory. Nothing is written to disk, and anything odd
/// about the zip is an error, as it comes from the internet.
enum SubDLArchive {
    private static let subtitleTypes = ["srt", "vtt", "ass", "ssa"]
    private static let largestSubtitle = 8 * 1024 * 1024

    /// How a file is packed. These are the only two kinds zips commonly use.
    private enum Method {
        static let stored = 0
        static let deflated = 8
    }

    /// The marks each part of a zip starts with.
    private enum Mark {
        static let file = 0x0403_4b50
        static let listing = 0x0201_4b50
        static let end = 0x0605_4b50
    }

    private struct Entry {
        let name: String
        let method: Int
        let compressed: Int
        let expanded: Int
        let localOffset: Int
        let checksum: UInt32
    }

    /// The list of files near the end of a zip.
    private struct Directory {
        let count: Int
        let offset: Int
        let size: Int
        /// Where the zip's closing record starts, right after the list.
        let end: Int
    }

    static func subtitle(from data: Data, season: Int?, episode: Int?) throws -> Data {
        let zip = ZipBytes(data: data)
        let directory = try directory(of: zip)
        let subtitles = try subtitles(in: directory, of: zip)
        let chosen = try choose(from: subtitles, season: season, episode: episode)
        return try unpack(chosen, from: zip, before: directory.offset)
    }

    /// Found from the end, as a zip may have a comment of up to 64 KB after its closing record.
    private static func directory(of zip: ZipBytes) throws -> Directory {
        guard zip.count >= 22 else { throw SubDLError.archive }
        let candidates = stride(from: zip.count - 22, through: max(0, zip.count - 65_557), by: -1)
        guard
            let end = candidates.first(where: {
                (try? zip.long(at: $0)) == Mark.end && (try? zip.short(at: $0 + 20)) == zip.count - $0 - 22
            }),
            // Zips split over several files aren't supported.
            try zip.short(at: end + 4) == 0, try zip.short(at: end + 6) == 0,
            try zip.short(at: end + 8) == zip.short(at: end + 10)
        else { throw SubDLError.archive }
        let directory = Directory(
            count: try zip.short(at: end + 10), offset: try zip.long(at: end + 16),
            size: try zip.long(at: end + 12), end: end)
        guard directory.count <= 1_000, directory.offset <= end, directory.size <= end - directory.offset
        else { throw SubDLError.archive }
        return directory
    }

    private static func subtitles(in directory: Directory, of zip: ZipBytes) throws -> [Entry] {
        var cursor = directory.offset
        var entries: [Entry] = []
        for _ in 0..<directory.count {
            guard cursor <= directory.end - 46, try zip.long(at: cursor) == Mark.listing else {
                throw SubDLError.archive
            }
            let nameLength = try zip.short(at: cursor + 28)
            let total = try 46 + nameLength + zip.short(at: cursor + 30) + zip.short(at: cursor + 32)
            guard total <= directory.end - cursor else { throw SubDLError.archive }
            let name = try zip.data(at: cursor + 46, count: nameLength)
            let entry = Entry(
                name: String(data: name, encoding: .utf8) ?? String(data: name, encoding: .windowsCP1252)
                    ?? "",
                method: try zip.short(at: cursor + 10), compressed: try zip.long(at: cursor + 20),
                expanded: try zip.long(at: cursor + 24), localOffset: try zip.long(at: cursor + 42),
                checksum: UInt32(try zip.long(at: cursor + 16)))
            let isEncrypted = try zip.short(at: cursor + 8) & 1 != 0
            if !isEncrypted, isUsable(entry) { entries.append(entry) }
            cursor += total
        }
        guard cursor == directory.offset + directory.size else { throw SubDLError.archive }
        return entries
    }

    private static func isUsable(_ entry: Entry) -> Bool {
        let file = entry.name as NSString
        // macOS adds hidden files beside the real ones.
        let isHidden = entry.name.hasPrefix("__MACOSX/") || file.lastPathComponent.hasPrefix("._")
        return subtitleTypes.contains(file.pathExtension.lowercased()) && !isHidden
            && [Method.stored, Method.deflated].contains(entry.method)
            && (1...largestSubtitle).contains(entry.expanded)
            && (1...largestSubtitle).contains(entry.compressed)
    }

    /// The only subtitle, or in a season's zip the one named after the episode.
    private static func choose(from entries: [Entry], season: Int?, episode: Int?) throws -> Entry {
        if entries.count == 1 { return entries[0] }
        guard let season, let episode else { throw SubDLError.archive }
        let pattern =
            "(?i)(?:s0*\(season)[ ._-]*e0*\(episode)(?![0-9])|(?<![0-9])0*\(season)x0*\(episode)(?![0-9]))"
        let matches = entries.filter { $0.name.range(of: pattern, options: .regularExpression) != nil }
        guard matches.count == 1 else { throw SubDLError.archive }
        return matches[0]
    }

    private static func unpack(_ entry: Entry, from zip: ZipBytes, before limit: Int) throws -> Data {
        // The file has a header of its own, which must agree with the list.
        let start = entry.localOffset
        guard start <= limit - 30, try zip.long(at: start) == Mark.file,
            try zip.short(at: start + 8) == entry.method, try zip.short(at: start + 6) & 1 == 0
        else { throw SubDLError.archive }
        let contents = try start + 30 + zip.short(at: start + 26) + zip.short(at: start + 28)
        guard contents <= limit, entry.compressed <= limit - contents else { throw SubDLError.archive }

        let packed = try zip.data(at: contents, count: entry.compressed)
        let unpacked = entry.method == Method.stored ? packed : try inflate(packed, size: entry.expanded)
        guard unpacked.count == entry.expanded, checksum(unpacked) == entry.checksum else {
            throw SubDLError.archive
        }
        return unpacked
    }

    private static func inflate(_ data: Data, size: Int) throws -> Data {
        #if canImport(Compression)
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, size,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw SubDLError.archive }
        return output
        #else
        throw SubDLError.archive
        #endif
    }

    private static let checksumTable: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = crc & 1 == 0 ? crc >> 1 : (crc >> 1) ^ 0xedb8_8320 }
        return crc
    }

    private static func checksum(_ data: Data) -> UInt32 {
        ~data.reduce(UInt32.max) { crc, byte in
            (crc >> 8) ^ checksumTable[Int((crc ^ UInt32(byte)) & 0xff)]
        }
    }
}

/// A zip's bytes, with numbers stored lowest byte first.
private struct ZipBytes {
    let data: Data
    var count: Int { data.count }

    func short(at offset: Int) throws -> Int {
        guard offset >= 0, offset <= count - 2 else { throw SubDLError.archive }
        let index = data.startIndex + offset
        return Int(data[index]) | Int(data[index + 1]) << 8
    }

    func long(at offset: Int) throws -> Int {
        try short(at: offset) | short(at: offset + 2) << 16
    }

    func data(at offset: Int, count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset <= self.count - count else { throw SubDLError.archive }
        let start = data.startIndex + offset
        return data.subdata(in: start..<(start + count))
    }
}
