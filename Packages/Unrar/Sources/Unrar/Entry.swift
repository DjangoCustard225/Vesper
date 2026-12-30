// SPDX-FileCopyrightText: 2021 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: MIT

import Cunrar
import Foundation

public struct Entry: Equatable, Sendable {
    /// Path
    public let fileName: String
    public let uncompressedSize: UInt64
    public let encrypted: Bool
    public let directory: Bool

    init(_ header: RARHeaderDataEx) {
        var _header: RARHeaderDataEx = header
        self.fileName = withUnsafePointer(to: &_header.FileName.0) { String(cString: $0) }
        self.uncompressedSize = UInt64(header.UnpSizeHigh) << 32 | UInt64(header.UnpSize)
        self.encrypted = header.Flags & UInt32(RHDF_ENCRYPTED) != 0
        self.directory = header.Flags & UInt32(RHDF_DIRECTORY) != 0
    }

    public static func == (lhs: Entry, rhs: Entry) -> Bool {
        return lhs.fileName == rhs.fileName
    }
}
