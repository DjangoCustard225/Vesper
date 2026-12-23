import Foundation

/// A parsed NNTP status response, e.g. "222 0 <id> body follows" → code 222.
public struct NNTPStatus: Equatable, Sendable {
    public let code: Int
    public let text: String

    public init?(line: Data) {
        guard let s = String(data: line, encoding: .utf8) ?? String(data: line, encoding: .isoLatin1) else {
            return nil
        }
        self.init(string: s)
    }

    public init?(string s: String) {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3,
            let code = Int(trimmed.prefix(3)),
            trimmed.prefix(3).allSatisfy(\.isNumber)
        else { return nil }
        self.code = code
        self.text = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
    }
}

/// One line of a multi-line response body after dot-processing.
public enum NNTPBodyLine: Equatable, Sendable {
    /// The terminating "." line — the multi-line block is complete.
    case terminator
    /// A content line with dot-stuffing removed (a leading ".." becomes ".").
    case content(Data)
}

/// The NNTP wire rules (RFC 3977) both engines share, kept apart from the sockets so they can be tested
/// without a server.
public enum NNTP {
    private static let dot: UInt8 = 0x2E  // '.'

    /// Apply RFC 3977 dot-unstuffing / terminator detection to a raw (CRLF-stripped) body line.
    public static func processBodyLine(_ line: Data) -> NNTPBodyLine {
        if line.count == 1, line.first == dot {
            return .terminator
        }
        if line.first == dot {
            // Remove exactly one leading stuffing dot.
            return .content(line.dropFirst())
        }
        return .content(line)
    }

    /// Encode a command for sending (CRLF-terminated, ASCII/Latin-1).
    public static func command(_ text: String) -> Data {
        Data((text + "\r\n").utf8)
    }
}
