// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import BackupAudit
import Classification
import DirlumeCore
import Foundation

/// Finding kind. Raw values are the persisted/exported wire format.
public enum RecommendationKind: String, Codable, Sendable {
    case review, include, toolMaintenance
    case spotlightExclusionReview
}
public struct Recommendation: Codable, Sendable, Identifiable {
    public var id: UUID = UUID()
    public var kind: RecommendationKind
    public var entryID: Int64
    public var path: FilePath
    public var explanation: String
    public var confidence: Confidence
    public var risk: String
    public var consequences: String
    public var ruleIDs: [String]
    public var spotlight: SpotlightSuggestion? = nil
}
public enum RecommendationEngine {
    public static func findings(
        entry: FileEntry, classifications: [ClassificationEvidence], policy: PolicyEvidence? = nil,
        protectedRoots: [FilePath] = []
    ) -> [Recommendation] {
        var results: [Recommendation] = []
        let managed = classifications.filter(\.isToolManagedCache)
        if !managed.isEmpty {
            let protected = protectedRoots.contains { $0.contains(entry.path) || entry.path.contains($0) }
            results.append(
                Recommendation(
                    kind: .toolMaintenance, entryID: entry.id, path: entry.path,
                    explanation:
                        "Recognized \(managed.map(\.friendlyTitle).joined(separator: ", ")); use the owning tool for maintenance",
                    confidence: .medium,
                    risk: protected
                        ? "Marked important; review protection before external maintenance"
                        : "Shared tool state; direct Trash is unavailable in Dirlume",
                    consequences: managed.map(\.friendlyRegeneration).joined(separator: " "), ruleIDs: managed.map(\.id)
                ))
        }
        let cleanup = classifications.filter(\.isCleanupCandidate)
        if !cleanup.isEmpty {
            let protected = protectedRoots.contains { $0.contains(entry.path) || entry.path.contains($0) }
            results.append(
                Recommendation(
                    kind: .review, entryID: entry.id, path: entry.path,
                    explanation: protected
                        ? "Important root is protected from cleanup"
                        : "Recognized \(cleanup.map(\.friendlyTitle).joined(separator:", ")); inspect contents before choosing cleanup or exclusion",
                    confidence: cleanup.map(\.confidence).contains(.low) ? .low : .medium,
                    risk: protected ? "Protected" : "Modification and regeneration evidence needs review",
                    consequences: cleanup.map(\.friendlyRegeneration).joined(separator: " ")
                        + " Exclusion reduces future input; it does not remove historical backups.",
                    ruleIDs: cleanup.map(\.id)))
        }
        if let spotlight = SpotlightSuggestions.candidate(entry: entry, classifications: classifications) {
            results.append(spotlight)
        }
        return results.map { r in
            var r = r
            let key = r.kind.rawValue + ":" + String(entry.generation) + ":" + r.ruleIDs.sorted().joined(separator: ",")
            r.id = UUID(stableHashOf: Data(key.utf8) + r.path.bytes)
            return r
        }
    }
}
