import Foundation

/// A file, or the piece of one, inside one volume of an archive.
struct RARPart: Sendable {
    let name: String
    /// Where its bytes are in the volume.
    let offset: Int64
    let length: Int64
    /// The whole file's size, when the archive says.
    let unpacked: Int64?
    /// Whether it began in an earlier volume.
    let before: Bool
    /// Whether it goes on in the next volume.
    let after: Bool
    let encrypted: Bool
    let compressed: Bool
    var cipher: RARCipher? = nil
}

/// What is in one volume of an archive.
struct RARVolume: Sendable {
    let parts: [RARPart]
    /// Whether another volume follows.
    let next: Bool
}

/// Finds videos stored uncompressed in RAR archives, so they can be streamed straight out of them.
/// `RAR4Reader` and `RAR5Reader` read the two formats' headers.
enum StoredRAR {
    private static let rar4Mark: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0]
    private static let rar5Mark: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 1, 0]
    /// More headers than any real volume has. A damaged one could otherwise be read forever.
    static let headerLimit = 100_000

    static func scan(_ resource: any ByteResource, keys: RARKeyStore? = nil) async throws -> RARVolume {
        let size = try await resource.size()
        guard size >= 8 else { throw UsenetError.unsupported }
        let mark = try await resource.read(offset: 0, count: 8, priority: .playback)
        let bytes = VolumeBytes(resource: resource, length: size)
        if mark.starts(with: rar4Mark) {
            var reader = RAR4Reader(volume: bytes, keys: keys)
            return try await reader.scan()
        }
        if mark == Data(rar5Mark) {
            var reader = RAR5Reader(volume: bytes, keys: keys)
            return try await reader.scan()
        }
        throw UsenetError.unsupported
    }

    /// Whether everything playback needs from a volume has been read: a file that goes on in the next
    /// volume is the last thing in this one, and nothing but an end marker fits in the last few bytes.
    /// Reading the marker itself would cost a whole article from the end of every volume.
    static func isComplete(_ part: RARPart?, end: Int64, length: Int64) -> Bool {
        part?.after == true || length - end < 64
    }

    /// Joins the pieces in each volume into whole videos.
    static func videos(_ volumes: [(Int, RARVolume)], startingAt firstID: Int) throws -> [UsenetVideo] {
        var videos: [UsenetVideo] = []
        var current: FileInPieces?
        for (position, (fileID, volume)) in volumes.enumerated() {
            if position == volumes.count - 1, volume.next { throw UsenetError.missingArticle }
            for part in volume.parts {
                guard part.length >= 0 else { throw UsenetError.corrupt }
                // A piece that continues a file must follow that file's last one, and nothing else may.
                guard part.before == (current != nil), current == nil || current?.name == part.name else {
                    throw UsenetError.missingArticle
                }
                var file = current ?? FileInPieces(first: part)
                try file.append(part, fileID: fileID)
                if part.after {
                    current = file
                } else {
                    current = nil
                    if let video = try file.video(id: firstID + videos.count, last: part) {
                        videos.append(video)
                    }
                }
            }
        }
        guard current == nil else { throw UsenetError.missingArticle }
        return videos
    }
}

/// One file being joined from its pieces.
private struct FileInPieces {
    let name: String
    let isVideo: Bool
    let unpacked: Int64?
    let cipher: RARCipher?
    var extents: [VideoExtent] = []
    var length: Int64 = 0

    init(first part: RARPart) {
        name = part.name
        isVideo = UsenetVideo.isVideo(part.name)
        unpacked = part.unpacked
        cipher = part.cipher
    }

    mutating func append(_ part: RARPart, fileID: Int) throws {
        if isVideo {
            if part.compressed { throw UsenetError.compressed }
            if part.encrypted && part.cipher == nil { throw UsenetError.encrypted }
            guard part.cipher?.key == cipher?.key, part.cipher?.iv == cipher?.iv else {
                throw UsenetError.corrupt
            }
        }
        extents.append(VideoExtent(fileID: fileID, offset: part.offset, length: part.length))
        length = try checkedAdd(length, part.length)
    }

    /// The finished video, once its pieces add up to the size the archive gives, or nil for another
    /// kind of file. Encryption pads a file to a multiple of 16 bytes.
    func video(id: Int, last: RARPart) throws -> UsenetVideo? {
        guard isVideo else { return nil }
        let plain = last.unpacked ?? unpacked
        if cipher != nil {
            guard let plain, plain > 0, plain <= length, length - plain < 16, length % 16 == 0 else {
                throw UsenetError.corrupt
            }
        } else if let plain, plain != length {
            throw UsenetError.corrupt
        }
        return UsenetVideo(
            id: id, name: (name as NSString).lastPathComponent, extents: extents, cipher: cipher,
            plainLength: plain)
    }
}

/// The bytes of one volume.
struct VolumeBytes {
    let resource: any ByteResource
    let length: Int64

    /// Exactly `count` bytes, or an error.
    func read(_ count: Int, at offset: Int64) async throws -> Data {
        let data = try await resource.read(offset: offset, count: count, priority: .playback)
        guard data.count == count else { throw UsenetError.corrupt }
        return data
    }

    /// Encrypted headers fill whole blocks of 16 bytes.
    static func paddedToBlock(_ count: Int) -> Int { (count + 15) & ~15 }
}

/// One header of a volume.
struct RARHeader {
    let bytes: Data
    /// Where the data it describes starts, right after it.
    let dataOffset: Int64
}
