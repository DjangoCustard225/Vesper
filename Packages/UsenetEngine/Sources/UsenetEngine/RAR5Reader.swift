import Foundation
import UsenetWire

/// Reads the headers of a RAR 5 volume. The format is at https://www.rarlab.com/technote.htm.
struct RAR5Reader {
    let volume: VolumeBytes
    let keys: RARKeyStore?
    /// How the headers are encrypted, once one has said they are.
    private var headerEncryption: Encryption?

    init(volume: VolumeBytes, keys: RARKeyStore?) {
        self.volume = volume
        self.keys = keys
    }

    private enum HeaderType {
        static let file: Int64 = 2
        static let encryption: Int64 = 4
        static let end: Int64 = 5
    }

    private enum HeaderFlag {
        static let extraFields: Int64 = 0x1
        static let data: Int64 = 0x2
        static let continuesFromPrevious: Int64 = 0x8
        static let continuesInNext: Int64 = 0x10
    }

    private enum FileFlag {
        static let folder: Int64 = 0x1
        static let date: Int64 = 0x2
        static let checksum: Int64 = 0x4
        static let unknownSize: Int64 = 0x8
    }

    private enum ExtraField {
        static let encryption: Int64 = 1
        static let link: Int64 = 5
    }

    /// The bits of a file's compression field that hold its method. Zero stores it as it is.
    private static let methodMask: Int64 = 0x380
    private static let largestHeader: Int64 = 1024 * 1024

    /// One header's bytes and where its fields start in them, after a checksum and its size.
    private struct Header {
        let bytes: Data
        let fieldsStart: Int
        let dataOffset: Int64
    }

    mutating func scan() async throws -> RARVolume {
        var offset: Int64 = 8
        var parts: [RARPart] = []
        for _ in 0..<StoredRAR.headerLimit {
            try Task.checkCancellation()
            guard offset <= volume.length - 7 else { throw UsenetError.corrupt }
            let header = try await nextHeader(at: offset)
            var fields = BinaryCursor(header.bytes, index: header.fieldsStart)
            let type = try fields.vint(), flags = try fields.vint()
            let extraSize = flags & HeaderFlag.extraFields != 0 ? try fields.vint() : 0
            let dataSize = flags & HeaderFlag.data != 0 ? try fields.vint() : 0
            guard extraSize <= header.bytes.count - fields.index else { throw UsenetError.corrupt }

            if type == HeaderType.encryption {
                guard headerEncryption == nil else { throw UsenetError.corrupt }
                let encryption = try Encryption(&fields, withIV: false)
                headerEncryption = encryption
                guard let keys else { throw UsenetError.encrypted }
                // Checks the password now, where the archive makes that possible.
                _ = try await encryption.cipher(keys)
            }
            if type == HeaderType.file,
                let part = try await part(
                    header, fields: &fields, flags: flags, extraSize: Int(extraSize), dataSize: dataSize)
            {
                parts.append(part)
            }
            offset = try checkedAdd(header.dataOffset, dataSize)
            guard offset <= volume.length else { throw UsenetError.corrupt }

            if type == HeaderType.end {
                return RARVolume(parts: parts, next: try fields.vint() & 1 != 0)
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

    private func nextHeader(at offset: Int64) async throws -> Header {
        let header =
            if let headerEncryption {
                try await encryptedHeader(at: offset, headerEncryption)
            } else {
                try await plainHeader(at: offset)
            }
        var start = BinaryCursor(header.bytes)
        guard UInt64(CRC32.checksum(of: header.bytes.dropFirst(4))) == (try start.uint(4)) else {
            // Without a password check in the archive, a wrong one is first noticed here.
            let passwordIsUnchecked = headerEncryption != nil && headerEncryption?.check == nil
            throw passwordIsUnchecked ? UsenetError.badPassword : UsenetError.corrupt
        }
        return header
    }

    private func plainHeader(at offset: Int64) async throws -> Header {
        let start = try await volume.read(Int(min(16, volume.length - offset)), at: offset)
        var cursor = BinaryCursor(start, index: 4)
        let size = try cursor.vint()
        guard size > 0, size <= Self.largestHeader,
            offset + Int64(cursor.index) + size <= volume.length
        else { throw UsenetError.corrupt }
        let whole = cursor.index + Int(size)
        return Header(
            bytes: try await volume.read(whole, at: offset), fieldsStart: cursor.index,
            dataOffset: offset + Int64(whole))
    }

    private func encryptedHeader(at offset: Int64, _ encryption: Encryption) async throws -> Header {
        guard let keys else { throw UsenetError.encrypted }
        guard offset <= volume.length - 32 else { throw UsenetError.corrupt }
        let iv = try await volume.read(16, at: offset)
        let cipher = try await encryption.cipher(keys, iv: iv)
        let start = offset + 16
        // Nonsense means damage if the password is known to be right, and a wrong password if not.
        let nonsense = cipher.passwordChecked ? UsenetError.corrupt : UsenetError.badPassword

        var cursor = BinaryCursor(try cipher.decrypt(try await volume.read(16, at: start)), index: 4)
        guard let size = try? cursor.vint(), size > 0, size <= Self.largestHeader else { throw nonsense }
        let whole = cursor.index + Int(size)
        let padded = VolumeBytes.paddedToBlock(whole)
        guard start + Int64(padded) <= volume.length else { throw nonsense }
        let bytes = try cipher.decrypt(try await volume.read(padded, at: start)).prefix(whole)
        return Header(
            bytes: Data(bytes), fieldsStart: cursor.index, dataOffset: start + Int64(padded))
    }

    // MARK: - Files

    /// The file a header describes, or nil for a folder.
    private func part(
        _ header: Header, fields: inout BinaryCursor, flags: Int64, extraSize: Int, dataSize: Int64
    ) async throws -> RARPart? {
        let fileFlags = try fields.vint(), unpacked = try fields.vint()
        _ = try fields.vint()  // Its attributes.
        if fileFlags & FileFlag.date != 0 { _ = try fields.uint(4) }
        if fileFlags & FileFlag.checksum != 0 { _ = try fields.uint(4) }
        let isCompressed = try fields.vint() & Self.methodMask != 0
        _ = try fields.vint()  // The system it was made on.
        let extraStart = header.bytes.count - extraSize
        let nameLength = try fields.vint()
        guard nameLength > 0, nameLength <= 4096, fields.index + Int(nameLength) <= extraStart,
            let name = String(data: try fields.data(Int(nameLength)), encoding: .utf8)
        else { throw UsenetError.corrupt }

        let extra = try await extraFields(
            BinaryCursor(header.bytes, index: extraStart),
            readsCipher: !isCompressed && UsenetVideo.isVideo(name))
        if fileFlags & FileFlag.folder != 0 { return nil }
        if extra.isLink { throw UsenetError.unsupported }
        return RARPart(
            name: name, offset: header.dataOffset, length: dataSize,
            unpacked: fileFlags & FileFlag.unknownSize != 0 ? nil : unpacked,
            before: flags & HeaderFlag.continuesFromPrevious != 0,
            after: flags & HeaderFlag.continuesInNext != 0,
            encrypted: extra.isEncrypted, compressed: isCompressed, cipher: extra.cipher)
    }

    private struct ExtraFields {
        var isEncrypted = false
        var isLink = false
        var cipher: RARCipher?
    }

    /// The optional fields at the end of a file's header, each with its own size.
    private func extraFields(_ start: BinaryCursor, readsCipher: Bool) async throws -> ExtraFields {
        var cursor = start
        var found = ExtraFields()
        while cursor.index < cursor.bytes.count {
            let size = try cursor.vint()
            guard size > 0, size <= cursor.bytes.count - cursor.index else { throw UsenetError.corrupt }
            var field = BinaryCursor(try cursor.data(Int(size)))
            switch try field.vint() {
            case ExtraField.encryption:
                found.isEncrypted = true
                if let keys, readsCipher {
                    found.cipher = try await Encryption(&field, withIV: true).cipher(
                        keys, headerChecked: headerEncryption != nil)
                }
            case ExtraField.link:
                found.isLink = true
            default:
                break
            }
        }
        return found
    }
}

/// How a RAR 5 archive's headers, or one of its files, are encrypted.
private struct Encryption {
    let salt: Data
    let logRounds: Int
    let iv: Data
    /// Tells whether a password is right, in archives that have it.
    let check: Data?
    let checkHash: Data?

    init(_ cursor: inout BinaryCursor, withIV: Bool) throws {
        guard try cursor.vint() == 0 else { throw UsenetError.unsupported }  // Only AES-256 exists.
        let hasCheck = try cursor.vint() & 1 != 0
        logRounds = Int(try cursor.uint(1))
        guard logRounds <= 20 else { throw UsenetError.unsupported }
        salt = try cursor.data(16)
        iv = withIV ? try cursor.data(16) : Data(repeating: 0, count: 16)
        check = hasCheck ? try cursor.data(8) : nil
        checkHash = hasCheck ? try cursor.data(4) : nil
    }

    func cipher(
        _ keys: RARKeyStore, iv override: Data? = nil, headerChecked: Bool = false
    ) async throws -> RARCipher {
        try await keys.rar5(
            salt: salt, logRounds: logRounds, iv: override ?? iv, check: check, checkHash: checkHash,
            headerChecked: headerChecked)
    }
}
