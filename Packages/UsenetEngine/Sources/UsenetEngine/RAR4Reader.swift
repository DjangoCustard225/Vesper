import Foundation
import UsenetWire

/// Reads the headers of a RAR 1.5 to 4 volume. The format is described in UnRAR's `technote.txt`.
struct RAR4Reader {
    let volume: VolumeBytes
    let keys: RARKeyStore?
    private var headersAreEncrypted = false

    init(volume: VolumeBytes, keys: RARKeyStore?) {
        self.volume = volume
        self.keys = keys
    }

    private enum HeaderType {
        static let archive: UInt64 = 0x73
        static let file: UInt64 = 0x74
        static let end: UInt64 = 0x7b
    }

    private enum ArchiveFlag {
        static let encryptedHeaders: UInt64 = 0x80
    }

    private enum FileFlag {
        static let continuesFromPrevious: UInt64 = 0x1
        static let continuesInNext: UInt64 = 0x2
        static let encrypted: UInt64 = 0x4
        static let largeSizes: UInt64 = 0x100
        static let salt: UInt64 = 0x400
    }

    /// On any header, that data follows it.
    private static let hasData: UInt64 = 0x8000
    /// On the end marker, that another volume follows.
    private static let hasNextVolume: UInt64 = 0x1
    /// The "compression" method that stores a file as it is.
    private static let stored: UInt64 = 0x30

    mutating func scan() async throws -> RARVolume {
        var offset: Int64 = 7
        var parts: [RARPart] = []
        for _ in 0..<StoredRAR.headerLimit {
            try Task.checkCancellation()
            guard offset <= volume.length - 7 else { throw UsenetError.corrupt }
            let header =
                headersAreEncrypted ? try await encryptedHeader(at: offset) : try await header(at: offset)

            var fields = BinaryCursor(header.bytes)
            let checksum = try fields.uint(2), type = try fields.uint(1), flags = try fields.uint(2)
            _ = try fields.uint(2)  // The header's size, already used.
            guard UInt64(CRC32.checksum(of: header.bytes.dropFirst(2)) & 0xffff) == checksum else {
                throw headersAreEncrypted ? UsenetError.badPassword : UsenetError.corrupt
            }
            var dataSize = flags & Self.hasData != 0 ? Int64(try fields.uint(4)) : 0

            if type == HeaderType.archive, flags & ArchiveFlag.encryptedHeaders != 0 {
                headersAreEncrypted = true
            }
            if type == HeaderType.file {
                let part = try await part(header, fields: &fields, flags: flags, packedLow: dataSize)
                dataSize = part.length
                parts.append(part)
            }
            offset = try checkedAdd(header.dataOffset, dataSize)
            guard offset <= volume.length else { throw UsenetError.corrupt }

            if type == HeaderType.end {
                return RARVolume(parts: parts, next: flags & Self.hasNextVolume != 0)
            }
            let isDone =
                type == HeaderType.file
                && StoredRAR.isComplete(parts.last, end: offset, length: volume.length)
            if isDone || offset == volume.length {
                return RARVolume(parts: parts, next: parts.last?.after == true)
            }
        }
        throw UsenetError.unsupported
    }

    // MARK: - Headers

    private func header(at offset: Int64) async throws -> RARHeader {
        let size = try Self.size(in: try await volume.read(7, at: offset))
        guard size >= 7, offset + Int64(size) <= volume.length else { throw UsenetError.corrupt }
        return RARHeader(bytes: try await volume.read(size, at: offset), dataOffset: offset + Int64(size))
    }

    /// An encrypted header has its own salt before it, and a wrong password shows as a senseless size.
    private func encryptedHeader(at offset: Int64) async throws -> RARHeader {
        guard let keys else { throw UsenetError.encrypted }
        guard offset <= volume.length - 24 else { throw UsenetError.corrupt }
        let cipher = try await keys.rar3(salt: try await volume.read(8, at: offset))
        let start = offset + 8
        let size = try Self.size(in: try cipher.decrypt(try await volume.read(16, at: start)))
        let padded = VolumeBytes.paddedToBlock(size)
        guard size >= 7, start + Int64(padded) <= volume.length else { throw UsenetError.badPassword }
        let bytes = try cipher.decrypt(try await volume.read(padded, at: start)).prefix(size)
        return RARHeader(bytes: Data(bytes), dataOffset: start + Int64(padded))
    }

    private static func size(in header: Data) throws -> Int {
        var cursor = BinaryCursor(header, index: 5)
        return Int(try cursor.uint(2))
    }

    // MARK: - Files

    /// `packedLow` is the lower half of the size of the file's data in this volume.
    private func part(
        _ header: RARHeader, fields: inout BinaryCursor, flags: UInt64, packedLow: Int64
    ) async throws -> RARPart {
        guard flags & Self.hasData != 0, header.bytes.count >= 32 else { throw UsenetError.corrupt }
        var packed = packedLow
        var unpacked = try fields.uint(4)
        _ = try fields.uint(1)  // The system it was made on.
        _ = try fields.uint(4)  // The file's checksum.
        _ = try fields.uint(4)  // Its date.
        let version = try fields.uint(1), method = try fields.uint(1)
        let nameLength = Int(try fields.uint(2))
        _ = try fields.uint(4)  // Its attributes.
        if flags & FileFlag.largeSizes != 0 {
            let packedHigh = try fields.uint(4), unpackedHigh = try fields.uint(4)
            guard packedHigh <= UInt64(Int64.max) >> 32 else { throw UsenetError.corrupt }
            packed |= Int64(packedHigh << 32)
            unpacked |= unpackedHigh << 32
        }
        let name = try Self.name(in: try fields.data(nameLength))
        let isEncrypted = flags & FileFlag.encrypted != 0

        var cipher: RARCipher?
        if isEncrypted, let keys, method == Self.stored, UsenetVideo.isVideo(name) {
            // Older versions used a different encryption.
            guard version >= 29 else { throw UsenetError.unsupported }
            let salt = flags & FileFlag.salt != 0 ? try fields.data(8) : Data()
            cipher = try await keys.rar3(salt: salt, checked: headersAreEncrypted)
        }
        let sizeIsUnknown = unpacked == UInt64.max || unpacked == UInt32.max
        return RARPart(
            name: name, offset: header.dataOffset, length: packed,
            unpacked: sizeIsUnknown ? nil : Int64(exactly: unpacked),
            before: flags & FileFlag.continuesFromPrevious != 0,
            after: flags & FileFlag.continuesInNext != 0,
            encrypted: isEncrypted, compressed: method != Self.stored, cipher: cipher)
    }

    /// The plain name, which a compressed Unicode one may follow after a zero.
    private static func name(in raw: Data) throws -> String {
        let plain = raw.prefix { $0 != 0 }
        guard let name = String(data: plain, encoding: .utf8) ?? String(data: plain, encoding: .isoLatin1),
            !name.isEmpty
        else { throw UsenetError.corrupt }
        return name
    }
}
