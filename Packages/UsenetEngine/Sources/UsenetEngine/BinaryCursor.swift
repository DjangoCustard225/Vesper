import Foundation

/// Reads numbers from bytes one after another, failing rather than running past the end.
struct BinaryCursor {
    let bytes: [UInt8]
    var index: Int
    init(_ data: Data, index: Int = 0) {
        bytes = Array(data)
        self.index = index
    }

    /// A number of `count` bytes, lowest first.
    mutating func uint(_ count: Int) throws -> UInt64 {
        guard count >= 0, count <= 8, index >= 0, index <= bytes.count - count else {
            throw UsenetError.corrupt
        }
        var value: UInt64 = 0
        for shift in 0..<count { value |= UInt64(bytes[index + shift]) << (shift * 8) }
        index += count
        return value
    }

    /// RAR 5's variable length number: seven bits to a byte, whose top bit says another follows.
    mutating func vint() throws -> Int64 {
        var value: UInt64 = 0
        for part in 0..<10 {
            let byte = try uint(1)
            guard part < 9 || byte <= 1 else { throw UsenetError.corrupt }
            value |= (byte & 127) << (part * 7)
            if byte & 128 == 0 {
                guard value <= UInt64(Int64.max) else { throw UsenetError.corrupt }
                return Int64(value)
            }
        }
        throw UsenetError.corrupt
    }

    mutating func data(_ count: Int) throws -> Data {
        guard count >= 0, index >= 0, index <= bytes.count - count else { throw UsenetError.corrupt }
        defer { index += count }
        return Data(bytes[index..<(index + count)])
    }
}
