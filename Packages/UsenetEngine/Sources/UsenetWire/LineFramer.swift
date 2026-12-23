import Foundation

/// Splits a byte stream into lines as it arrives. NNTP is line-oriented and CRLF-terminated; this keeps
/// partial reads and yields complete lines, without their CRLF or LF.
public struct LineFramer: Sendable {
    private var buffer = Data()

    public init() {}

    /// Append freshly-read bytes and return every complete line now available.
    /// A trailing partial line (no terminator yet) stays buffered for the next append.
    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        return drainCompleteLines()
    }

    /// How many buffered bytes haven't been terminated by a newline yet.
    public var pendingCount: Int { buffer.count }

    /// Scan the buffer once, emitting each complete line as a slice of the buffer (no per-line
    /// copy), then keep only the unterminated tail. (Compacting after every line is O(n²) over a
    /// large article body.)
    private mutating func drainCompleteLines() -> [Data] {
        let lf: UInt8 = 0x0A
        let cr: UInt8 = 0x0D
        var ranges: [Range<Int>] = []
        var consumedUpTo = 0

        buffer.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var lineStart = 0
            let n = bytes.count
            var i = 0
            while i < n {
                if bytes[i] == lf {
                    var end = i
                    if end > lineStart, bytes[end - 1] == cr { end -= 1 }
                    ranges.append(lineStart..<end)
                    lineStart = i + 1
                }
                i += 1
            }
            consumedUpTo = lineStart
        }

        let base = buffer.startIndex
        let lines = ranges.map { buffer[(base + $0.lowerBound)..<(base + $0.upperBound)] }
        // Keep only the unterminated tail; done once instead of per line. The emitted slices keep
        // the old storage alive, so this never copies line bytes.
        if consumedUpTo > 0 {
            buffer = consumedUpTo < buffer.count ? Data(buffer[(base + consumedUpTo)...]) : Data()
        }
        return lines
    }
}
