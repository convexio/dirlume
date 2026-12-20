// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import DirlumeCore
import Foundation

/// A malformed command line; reported with exit status 2.
struct UsageError: Error, LocalizedError, Equatable {
    var errorDescription: String?
}

/// Consumes options from a command line. Unparsable or out-of-range values are usage errors,
/// never silently replaced by a default.
struct Arguments {
    var remaining: [String]
    init<S: Sequence<String>>(_ arguments: S) { remaining = Array(arguments) }

    mutating func option(_ name: String) throws -> String? {
        guard let i = remaining.firstIndex(of: name) else { return nil }
        guard i + 1 < remaining.count else { throw UsageError(errorDescription: "Missing value for \(name)") }
        let value = remaining[i + 1]
        remaining.removeSubrange(i...i + 1)
        return value
    }
    mutating func number<T: FixedWidthInteger>(_ name: String, in range: ClosedRange<T>) throws -> T? {
        guard let value = try option(name) else { return nil }
        guard let parsed = T(value), range.contains(parsed) else {
            throw UsageError(errorDescription: "\(name) requires an integer in \(range.lowerBound)…\(range.upperBound)")
        }
        return parsed
    }
    mutating func flag(_ name: String) -> Bool {
        guard let i = remaining.firstIndex(of: name) else { return false }
        remaining.remove(at: i)
        return true
    }
    mutating func required(_ name: String) throws -> String {
        guard let value = try option(name) else { throw DirlumeError.message("Missing \(name)") }
        return value
    }
    /// Every repeated `--bind-cache RULE=/absolute/path` for a known non-project rule.
    mutating func cacheBindings(rules: [Rule]) throws -> [CacheBinding] {
        var bindings: [CacheBinding] = []
        while let value = try option("--bind-cache") {
            let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[1].hasPrefix("/"),
                let rule = rules.first(where: { $0.id == parts[0] && $0.scope != .project })
            else { throw DirlumeError.message("Cache binding requires a known global RULE=/absolute/path") }
            bindings.append(
                CacheBinding(
                    root: FilePath(String(parts[1])), family: rule.family,
                    provenance: "Explicit CLI binding for \(rule.id)", ruleID: rule.id))
        }
        return bindings
    }
}
