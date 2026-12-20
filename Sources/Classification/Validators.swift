// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import DirlumeCore
import Foundation

/// Result of a named whole-root validator. `evidence == nil` means the format was not confirmed.
struct ValidatorOutcome {
    var evidence: [String]?
    /// The bounded inspection stopped early; recorded as an inspection-budget limit.
    var limited = false
}

extension StructureValidator {
    /// Checks one structural match `path` (already known to be a local non-link node).
    func accepts(_ path: FilePath, token: ChangeToken, classifier: Classifier) -> Bool {
        let name = path.name
        switch self {
        case .homebrewDownloadKey:
            let bytes = Array(name.utf8)
            return token.kind == .file && bytes.count > 66 && bytes[64] == 45 && bytes[65] == 45
                && bytes.prefix(64).allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
                && ![".incomplete", ".part", ".lock"].contains(where: { name.hasSuffix($0) })
        case .artifactHeader:
            guard token.kind == .file else { return false }
            if name.hasSuffix(".jar") || name.hasSuffix(".zip") {
                return (try? classifier.prefixBytes(path, 4)) == Data([0x50, 0x4b, 0x03, 0x04])
            }
            if name.hasSuffix(".pom") { return Self.isPOM(path) }
            if name.hasSuffix(".mod") { return Self.isGoModule(path) }
            return false
        }
    }
    private static func isPOM(_ path: FilePath) -> Bool {
        guard let data = try? BoundedRead.data(path), var text = String(data: data, encoding: .utf8) else {
            return false
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var prologParts = 0
        while text.hasPrefix("<?") || text.hasPrefix("<!--") {
            guard prologParts < 16 else { return false }
            prologParts += 1
            let endMarker = text.hasPrefix("<?") ? "?>" : "-->"
            guard let end = text.range(of: endMarker) else { return false }
            text = String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard text.hasPrefix("<project"), let boundary = text.dropFirst(8).first else { return false }
        return [">", " ", "\n", "\t", "\r"].contains(String(boundary)) && text.contains("</project>")
    }
    private static func isGoModule(_ path: FilePath) -> Bool {
        guard let data = try? BoundedRead.data(path), let text = String(data: data, encoding: .utf8) else {
            return false
        }
        return text.split(separator: "\n").contains(where: {
            let line = $0.trimmingCharacters(in: .whitespaces)
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            return fields.count >= 2 && fields[0] == "module" && !fields[1].hasPrefix("//")
        })
    }
}

extension RuleValidator {
    /// Diagnostic recorded when the validator does not confirm the format.
    func failure(limited: Bool) -> (code: DiagnosticCode, message: String) {
        switch self {
        case .npmCacacheIntegrity:
            (.integrityUnconfirmed, "A bounded npm index/content integrity association was not confirmed.")
        case .pnpmV11Store: (.storeFormatUnconfirmed, "The supported pnpm v11 SQLite store format was not confirmed.")
        case .uvCacheLayout, .playwrightRegistry:
            (
                limited ? .inspectionBudgetReached : .managedSignatureUnconfirmed,
                "The location matches a tool-cache role, but its supported format/registry evidence was not confirmed; direct cleanup is not inferred."
            )
        }
    }
    func validate(_ root: FilePath, matches: [String], classifier: Classifier) -> ValidatorOutcome {
        switch self {
        case .npmCacacheIntegrity:
            return ValidatorOutcome(evidence: Self.npmIntegrity(root, locations: matches) ? [] : nil)
        case .pnpmV11Store:
            let header = try? classifier.prefixBytes(root.appending("v11/index.db"), 16)
            return ValidatorOutcome(evidence: header == Data("SQLite format 3\0".utf8) ? [] : nil)
        case .uvCacheLayout: return classifier.uvCacheEvidence(root)
        case .playwrightRegistry: return classifier.playwrightEvidence(root)
        }
    }
    private static func npmIntegrity(_ root: FilePath, locations: [String]) -> Bool {
        for location in locations where location.hasPrefix("index-v5/") {
            guard let data = try? BoundedRead.data(root.appending(location)),
                let text = String(data: data, encoding: .utf8)
            else { continue }
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let bytes = Data(parts[1].utf8)
                let checksum = Insecure.SHA1.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                guard checksum == parts[0],
                    let record = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                    let integrity = record["integrity"] as? String,
                    record["key"] is String, let size = record["size"] as? Int, size >= 0, size <= 65536,
                    integrity.hasPrefix("sha512-"), let expected = Data(base64Encoded: String(integrity.dropFirst(7))),
                    expected.count == 64
                else { continue }
                let hex = expected.map { String(format: "%02x", $0) }.joined()
                let contentPath =
                    "content-v2/sha512/" + hex.prefix(2) + "/" + hex.dropFirst(2).prefix(2) + "/" + hex.dropFirst(4)
                if let content = try? BoundedRead.data(root.appending(contentPath)), content.count == size,
                    Data(SHA512.hash(data: content)) == expected
                {
                    return true
                }
            }
        }
        return false
    }
}

extension ProjectMarker.Check {
    /// Validates a sibling marker. Without a check, any non-empty UTF-8 text file within `limit` passes.
    static func accepts(_ check: Self?, path: FilePath, limit: Int) -> Bool {
        if check?.directory == true { return (try? Metadata.token(path).kind) == .directory }
        guard let bytes = try? BoundedRead.data(path, limit: limit), let text = String(data: bytes, encoding: .utf8),
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        guard let check else { return true }
        if check.jsonObject == true, !((try? JSONSerialization.jsonObject(with: bytes)) is [String: Any]) {
            return false
        }
        if let any = check.containsAny, !any.contains(where: { text.contains($0) }) { return false }
        if let all = check.containsAll, !all.allSatisfy({ text.contains($0) }) { return false }
        return true
    }
}
