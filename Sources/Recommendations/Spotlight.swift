// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import Darwin
import DirlumeCore
import Foundation

public enum SpotlightExclusionStatus: String, Codable, Sendable {
    case unknown, userConfirmed, verified
    // Verified is reserved for a validated policy reader. This version never emits it.
}
public enum SpotlightReviewDecision: String, Codable, Sendable {
    case excluded, keepSearchable, dismissed
    public var title: String {
        switch self {
        case .excluded: "User-confirmed excluded"
        case .keepSearchable: "Kept searchable"
        case .dismissed: "Dismissed"
        }
    }
}
public struct SpotlightReference: Codable, Sendable {
    public var token: ChangeToken
    public var volumeUUID: String
    public var bootSession: String
    public init(token: ChangeToken, volumeUUID: String, bootSession: String) {
        self.token = token
        self.volumeUUID = volumeUUID
        self.bootSession = bootSession
    }
}
public struct SpotlightSuggestion: Codable, Sendable {
    public var observedFiles: Int64
    /// Used only to match local review receipts. Removed from report DTOs.
    public var reference: SpotlightReference?
}
public struct SpotlightReview: Codable, Sendable, Identifiable {
    public var id = UUID()
    public var path: FilePath
    public var reference: SpotlightReference
    public var decision: SpotlightReviewDecision
    public var recordedAt: Date
    public init(entry: FileEntry, decision: SpotlightReviewDecision, bootSession: String, recordedAt: Date = Date())
        throws
    {
        guard entry.kind == .directory, entry.error == nil, !entry.cloud, !entry.package,
            let token = entry.token, let volume = entry.volumeUUID, !volume.isEmpty,
            bootSession != "unavailable", entry.path.lossless
        else {
            throw DirlumeError.message("A local folder with established identity is required for a Spotlight review")
        }
        path = entry.path
        reference = SpotlightReference(token: token, volumeUUID: volume, bootSession: bootSession)
        self.decision = decision
        self.recordedAt = recordedAt
    }
    public func applies(path: FilePath, reference other: SpotlightReference?, currentBoot: String) -> Bool {
        guard let other, currentBoot != "unavailable" else { return false }
        return self.path == path && reference.bootSession == currentBoot && other.bootSession == currentBoot
            && reference.volumeUUID == other.volumeUUID && reference.token.sameObject(other.token)
    }
}
public struct SpotlightEvidence: Codable, Sendable {
    public private(set) var status: SpotlightExclusionStatus
    public private(set) var decision: SpotlightReviewDecision?
    public private(set) var recordedAt: Date?
    public private(set) var reason: String
    public static func assess(
        path: FilePath, reference: SpotlightReference?, review: SpotlightReview?, currentBoot: String
    ) -> Self {
        if let review, review.applies(path: path, reference: reference, currentBoot: currentBoot) {
            return Self(
                status: review.decision == .excluded ? .userConfirmed : .unknown,
                decision: review.decision, recordedAt: review.recordedAt,
                reason:
                    "User review recorded for this folder. Current Search Privacy policy has not been independently verified."
            )
        }
        return Self(
            status: .unknown, decision: nil, recordedAt: nil,
            reason: review == nil
                ? "Folder exclusion status is unknown. Missing Spotlight results do not prove exclusion."
                : "The saved review no longer matches this folder or boot session; review Search Privacy again.")
    }
}
public struct SpotlightReviewHistory: Codable, Sendable {
    public var schemaVersion = 1
    public var reviews: [SpotlightReview] = []
    public init() {}
    enum CodingKeys: String, CodingKey { case schemaVersion, reviews }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion == 1 else { throw DirlumeError.message("Unsupported Spotlight review history version") }
        reviews = try c.decode([SpotlightReview].self, forKey: .reviews)
        guard reviews.count <= 10000, Set(reviews.map(\.path)).count == reviews.count else {
            throw DirlumeError.message("Invalid or oversized Spotlight review history")
        }
    }
}
public enum SpotlightSuggestions {
    public static let minimumFiles: Int64 = 1000
    public static let kind = RecommendationKind.spotlightExclusionReview
    public static let instructionsURL = URL(
        string: "https://support.apple.com/en-gb/guide/mac-help/mchl1bb43b84/26/mac/26")!
    // Best-effort navigation, with an ordinary System Settings application fallback.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Spotlight-Settings.extension")!
    public static let consequences =
        "Files in this folder may disappear from Spotlight searches and searches in apps that use Spotlight. Backup policy and file contents are unchanged. Indexing activity and performance savings have not been measured."

    public static func eligiblePath(_ path: FilePath, home: FilePath = FilePath(NSHomeDirectory())) -> Bool {
        guard path.lossless, path.bytes.first == 47, !path.bytes.contains(0), !path.contains(home) else { return false }
        let parts = path.display.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0.hasPrefix(".") || $0.lowercased().hasSuffix(".noindex") })
        else { return false }
        if ["System", "bin", "sbin", "usr", "private", "var", "tmp", "dev"].contains(parts[0]) { return false }
        if parts.count == 1 { return false }
        if parts.count == 2 && ["Users", "Volumes"].contains(parts[0]) { return false }
        let broad = ["Library", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music"]
            .map { home.appending($0) }
        guard !broad.contains(path) else { return false }
        let packageExtensions = [".app", ".bundle", ".framework", ".plugin", ".photoslibrary"]
        return !parts.contains { part in packageExtensions.contains { part.lowercased().hasSuffix($0) } }
            && !home.appending("Library/CloudStorage").contains(path)
            && !home.appending("Library/Mobile Documents").contains(path)
    }
    public static func candidate(
        entry: FileEntry, classifications: [ClassificationEvidence], bootSession: String? = nil,
        home: FilePath = FilePath(NSHomeDirectory())
    ) -> Recommendation? {
        let evidence = classifications.filter { $0.category.isCleanupCandidate && $0.confidence != .low }
        guard entry.kind == .directory, entry.error == nil, entry.unknownCount == 0, !entry.cloud, !entry.package,
            entry.fileCount >= minimumFiles, let token = entry.token, let volume = entry.volumeUUID, !volume.isEmpty,
            ["apfs", "hfs"].contains(entry.filesystem ?? ""), !evidence.isEmpty, eligiblePath(entry.path, home: home)
        else { return nil }
        let boot = bootSession ?? SystemIdentity.bootSession
        guard boot != "unavailable" else { return nil }
        return Recommendation(
            kind: kind, entryID: entry.id, path: entry.path,
            explanation:
                "Recognized \(Set(evidence.map(\.family)).sorted().joined(separator: ", ")) generated or dependency tree; review Spotlight exclusion",
            confidence: .medium, risk: "Searchability needs review",
            consequences: consequences, ruleIDs: evidence.map(\.id).sorted(),
            spotlight: SpotlightSuggestion(
                observedFiles: entry.fileCount,
                reference: SpotlightReference(token: token, volumeUUID: volume, bootSession: boot)))
    }
    /// Refresh only the selected folder; never rename it, create markers, or edit privacy settings.
    public static func prepare(entry: FileEntry) throws -> FileEntry {
        guard eligiblePath(entry.path), let expected = entry.token, !expected.dataless else {
            throw DirlumeError.message("This location is outside the Spotlight suggestion scope")
        }
        let fd = try Metadata.openDirectory(entry.path)
        defer { close(fd) }
        let fresh = try Metadata.observe(entry.path, depth: entry.depth)
        guard let token = fresh.token, expected.sameObject(token), fresh.volumeUUID == entry.volumeUUID,
            fresh.error == nil, fresh.kind == .directory, !fresh.cloud, !fresh.package,
            ["apfs", "hfs"].contains(fresh.filesystem ?? "")
        else {
            throw DirlumeError.message(
                "Folder identity or availability changed; rescan before reviewing Spotlight settings")
        }
        var value = fresh
        value.id = entry.id
        value.generation = entry.generation
        value.parentID = entry.parentID
        value.fileCount = entry.fileCount
        value.unknownCount = entry.unknownCount
        value.logicalTotal = entry.logicalTotal
        value.allocatedTotal = entry.allocatedTotal
        value.dataTotal = entry.dataTotal
        return value
    }
}
