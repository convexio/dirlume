// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation

/// Presentation only: shortening never changes a path's byte identity.
public enum PathPresentation {
    public static func abbreviated(_ path: FilePath, home: FilePath = FilePath(NSHomeDirectory())) -> String {
        let value: String
        if path == home {
            value = "~"
        } else if home.contains(path) {
            value = "~" + String(decoding: path.bytes.dropFirst(home.bytes.count), as: UTF8.self)
        } else {
            value = path.display
        }
        return value.unicodeScalars.map { scalar in
            switch scalar.value {
            case 10: "\\n"
            case 13: "\\r"
            case 9: "\\t"
            case 0..<32, 127: String(format: "\\u{%02X}", scalar.value)
            default: String(scalar)
            }
        }.joined()
    }

    /// A character budget for console output. Native views use measured-width
    /// middle truncation instead. Swift Character boundaries keep graphemes whole.
    public static func shortened(_ text: String, characters: Int) -> String {
        guard characters > 0 else { return "" }
        guard text.count > characters else { return text }
        guard characters > 1 else { return "…" }
        let prefix = (characters - 1) / 2
        return String(text.prefix(prefix)) + "…" + String(text.suffix(characters - prefix - 1))
    }
}
