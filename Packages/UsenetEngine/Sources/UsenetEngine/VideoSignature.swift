import Foundation

extension UsenetVideo {
    /// Whether these are the first bytes of a video, going by the marks each format starts with.
    static func looksLikeVideo(_ head: Data) -> Bool {
        isMatroska(head) || isAVI(head) || isMP4(head) || isMPEG(head) || isTransportStream(head)
    }

    private static func isMatroska(_ head: Data) -> Bool {
        head.starts(with: [0x1a, 0x45, 0xdf, 0xa3])
    }

    private static func isAVI(_ head: Data) -> Bool {
        head.count >= 12 && head.starts(with: Data("RIFF".utf8))
            && head.subdata(in: 8..<12) == Data("AVI ".utf8)
    }

    private static func isMP4(_ head: Data) -> Bool {
        let kind = String(decoding: head.dropFirst(4).prefix(4), as: UTF8.self)
        return head.count >= 8 && ["ftyp", "moov", "mdat", "wide", "free"].contains(kind)
    }

    private static func isMPEG(_ head: Data) -> Bool {
        head.starts(with: [0, 0, 1])
    }

    /// Packets of 188 bytes each start with 0x47. Blu-ray's have a 4 byte time before them.
    private static func isTransportStream(_ head: Data) -> Bool {
        let sync: UInt8 = 0x47
        return (head.count >= 189 && head[0] == sync && head[188] == sync)
            || (head.count >= 197 && head[4] == sync && head[196] == sync)
    }
}
