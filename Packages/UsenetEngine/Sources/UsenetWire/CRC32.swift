import CUsenetCrypto
import Foundation

/// Standard CRC-32 (IEEE 802.3, polynomial 0xEDB88320): what yEnc and RAR check their data with.
public struct CRC32: Sendable {
    private var state: UInt32 = 0xFFFF_FFFF

    public init() {}

    /// Feed more bytes into the running checksum.
    public mutating func update(_ data: Data) {
        let current = state
        state = data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress, raw.count > 0 else { return current }
            return vesper_crc32_update(current, base, raw.count)
        }
    }

    /// The current checksum value.
    public var checksum: UInt32 { state ^ 0xFFFF_FFFF }

    /// One-shot convenience.
    public static func checksum(of data: Data) -> UInt32 {
        var c = CRC32()
        c.update(data)
        return c.checksum
    }
}
