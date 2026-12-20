// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation

/// Pinned release formats, checked without loading or executing marshalled bytecode.
enum CPythonBytecode {
    // CPython release tags: 3.12.0, 3.13.0, 3.14.0, 3.15.0.
    static let magicNumbers: [String: UInt16] = ["312": 3531, "313": 3571, "314": 3627, "315": 3666]
    static func sourceName(cacheName: String, header: Data) -> String? {
        guard cacheName.hasSuffix(".pyc"), let separator = cacheName.range(of: ".cpython-", options: .backwards),
            separator.lowerBound != cacheName.startIndex, header.count == 16
        else { return nil }
        let suffix = String(cacheName[separator.upperBound...].dropLast(4))
        let components = suffix.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = Array(header)
        guard let tag = components.first, let magic = magicNumbers[String(tag)],
            components.count == 1 || (components.count == 2 && ["opt-1", "opt-2"].contains(String(components[1]))),
            bytes[0] == UInt8(magic & 255), bytes[1] == UInt8(magic >> 8), bytes[2] == 13, bytes[3] == 10,
            bytes[4] & 0xfc == 0, bytes[5] == 0, bytes[6] == 0, bytes[7] == 0
        else { return nil }
        return String(cacheName[..<separator.lowerBound]) + ".py"
    }
}
