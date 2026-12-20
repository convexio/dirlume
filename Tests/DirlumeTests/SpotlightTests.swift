// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import BackupAudit
import Classification
import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Recommendations
import Reporting
import Testing

@testable import DirlumeApp

struct SpotlightFixture {
    let root: URL
    let target: FilePath
    init(files: Int = 0) throws {
        // A visible, owned fixture: /private/tmp, /var and dot-prefixed runner dirs (e.g. ~/.cache/act)
        // are deliberately outside Spotlight suggestion scope, so fall back to Home when CWD is ineligible.
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let base =
            SpotlightSuggestions.eligiblePath(FilePath(cwd.appendingPathComponent("probe")))
            ? cwd
            : FileManager.default.homeDirectoryForCurrentUser
        root = base.appendingPathComponent("Dirlume-Spotlight-Test-" + UUID().uuidString)
        target = FilePath(root.appendingPathComponent("project/target"))
        try FileManager.default.createDirectory(
            at: target.appending("debug").url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try Data("[package]\nname = \"spotlight-fixture\"\nversion = \"0.1.0\"\n".utf8)
            .write(to: root.appendingPathComponent("project/Cargo.toml"))
        try Data("{}".utf8).write(to: target.appending(".rustc_info.json").url)
        for n in 0..<files { try Data().write(to: target.appending("debug/object-\(n).rlib").url) }
    }
    func entry(files: Int64 = 2000) throws -> FileEntry {
        var entry = try Metadata.observe(target)
        entry.id = 42
        entry.generation = 7
        entry.fileCount = files
        return entry
    }
    func classes() throws -> [ClassificationEvidence] { try Classifier().classify(entry()) }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

@Test func spotlightCandidatesRequireContextAndFileCountIndependentlyOfBackupPolicy() throws {
    let f = try SpotlightFixture()
    defer { f.clean() }
    var entry = try f.entry()
    let classes = try f.classes()
    #expect(classes.contains { $0.id == "rust.target" })
    let eligible = RecommendationEngine.findings(
        entry: entry, classifications: classes, policy: PolicyEvidence(.eligible, "fixture"))
    let excluded = RecommendationEngine.findings(
        entry: entry, classifications: classes, policy: PolicyEvidence(.excluded, "fixture"))
    let first = try #require(eligible.first { $0.kind == SpotlightSuggestions.kind })
    #expect(first.id == excluded.first(where: { $0.kind == SpotlightSuggestions.kind })?.id)
    #expect(first.spotlight?.observedFiles == 2000)
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: []) == nil)
    var low = classes
    for index in low.indices { low[index].confidence = .low }
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: low) == nil)
    var state = classes
    for index in state.indices { state[index].category = .applicationState }
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: state) == nil)
    entry.fileCount = 999
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: classes) == nil)
    entry.fileCount = 1000
    entry.logicalTotal = 0
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: classes) != nil)
    entry.unknownCount = 1
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: classes) == nil)
}

@Test func spotlightSuggestionsSuppressBroadHiddenNoindexPackageAndProviderScopes() throws {
    let f = try SpotlightFixture()
    defer { f.clean() }
    let home = FilePath("/Users/fixture")
    let paths = [
        "/", "/Users", "/Users/fixture", "/Users/fixture/Library", "/Users/fixture/Documents",
        "/Volumes/CacheDisk", "/System/Library/cache", "/private/tmp/cache", "/Users/fixture/.cache/build",
        "/Users/fixture/projects/cache.noindex/target", "/Users/fixture/projects/CACHE.NoIndex",
        "/Applications/Example.app/Contents/target", "/Users/fixture/Library/CloudStorage/Provider/target",
    ]
    for path in paths { #expect(!SpotlightSuggestions.eligiblePath(FilePath(path), home: home)) }
    #expect(SpotlightSuggestions.eligiblePath(FilePath("/Users/fixture/Projects/demo/target"), home: home))
    var entry = try f.entry()
    let classes = try f.classes()
    entry.package = true
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: classes) == nil)
    entry.package = false
    entry.cloud = true
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: classes) == nil)
    entry.cloud = false
    entry.filesystem = "smbfs"
    #expect(SpotlightSuggestions.candidate(entry: entry, classifications: classes) == nil)
}

@Test func spotlightUserReportsNeverBecomeVerifiedAndAreBoundToFolderVolumeAndBoot() throws {
    let f = try SpotlightFixture()
    defer { f.clean() }
    let entry = try f.entry()
    let review = try SpotlightReview(entry: entry, decision: .excluded, bootSession: "boot-a")
    let reference = review.reference
    #expect(
        SpotlightEvidence.assess(path: entry.path, reference: reference, review: nil, currentBoot: "boot-a").status
            == .unknown)
    let confirmed = SpotlightEvidence.assess(
        path: entry.path, reference: reference, review: review, currentBoot: "boot-a")
    #expect(confirmed.status == .userConfirmed)
    #expect(confirmed.status != .verified)
    var churned = reference
    churned.token.modifiedSeconds += 1
    churned.token.changedSeconds += 1
    #expect(review.applies(path: entry.path, reference: churned, currentBoot: "boot-a"))
    var replaced = reference
    replaced.token.inode += 1
    var remounted = reference
    remounted.volumeUUID = "different-volume"
    for other in [replaced, remounted] {
        #expect(
            SpotlightEvidence.assess(path: entry.path, reference: other, review: review, currentBoot: "boot-a").status
                == .unknown)
    }
    #expect(!review.applies(path: entry.path.appending("child"), reference: reference, currentBoot: "boot-a"))
    #expect(!review.applies(path: entry.path, reference: reference, currentBoot: "boot-b"))
}

@Test func spotlightHistoryIsVersionedAndCannotImportVerifiedPolicyClaims() throws {
    var history = SpotlightReviewHistory()
    let f = try SpotlightFixture()
    defer { f.clean() }
    let review = try SpotlightReview(entry: f.entry(), decision: .keepSearchable, bootSession: "fixture")
    history.reviews = [review]
    #expect(
        try Codec.decoder().decode(SpotlightReviewHistory.self, from: Codec.encoder().encode(history)).reviews.count
            == 1)
    history.reviews.append(review)
    #expect(throws: DirlumeError.self) {
        _ = try Codec.decoder().decode(SpotlightReviewHistory.self, from: Codec.encoder().encode(history))
    }
    #expect(throws: DirlumeError.self) {
        _ = try Codec.decoder().decode(
            SpotlightReviewHistory.self, from: Data(#"{"schemaVersion":2,"reviews":[]}"#.utf8))
    }
    #expect(SpotlightReviewDecision(rawValue: "verified") == nil)
}

@Test func spotlightReportsKeepUserEvidenceSeparateAndRedactIdentityReferences() throws {
    let f = try SpotlightFixture()
    defer { f.clean() }
    let entry = try f.entry()
    let finding = try #require(
        RecommendationEngine.findings(entry: entry, classifications: f.classes()).first {
            $0.kind == SpotlightSuggestions.kind
        })
    let review = try SpotlightReview(entry: entry, decision: .excluded, bootSession: "fixture")
    let evidence = SpotlightEvidence.assess(
        path: entry.path, reference: review.reference, review: review, currentBoot: "fixture")
    let builder = ReportBuilder(redact: true)
    let item = builder.item(
        entry, policy: PolicyEvidence(.eligible, "Current backup policy"), recommendations: [finding],
        spotlight: evidence)
    #expect(item.policy?.state == .eligible)
    #expect(item.spotlight?.status == .userConfirmed)
    #expect(item.recommendations.first?.spotlight?.reference == nil)
    let session = ScanSession(id: entry.generation, roots: [entry.path], state: .completed, entries: 1)
    let report = builder.report(session: session, items: [item], selectionComplete: true)
    let json = try Codec.encoder().encode(report)
    let decoded = try JSONSerialization.jsonObject(with: json)
    let text = String(
        decoding: try JSONSerialization.data(withJSONObject: decoded, options: [.fragmentsAllowed]), as: UTF8.self)
    #expect(!text.contains(entry.path.display))
    #expect(!text.contains(entry.path.bytes.base64EncodedString()))
    #expect(ReportBuilder.markdown(report).contains("Spotlight exclusion: userConfirmed"))
    let path = f.root.appendingPathComponent("report.md")
    let stream = try ReportStream(destination: path, session: session, builder: builder, markdown: true)
    try stream.append(item)
    try stream.finish()
    #expect(try String(contentsOf: path, encoding: .utf8).contains("Spotlight exclusion: userConfirmed"))
    var old = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
    var items = try #require(old["items"] as? [[String: Any]])
    items[0].removeValue(forKey: "spotlight")
    old["items"] = items
    #expect(
        try Codec.decoder().decode(Report.self, from: JSONSerialization.data(withJSONObject: old)).items[0].spotlight
            == nil)
}

@MainActor @Test func spotlightWorkflowPersistsManualChoicesWithoutChangingBackupPreferencesOrFolderContents()
    async throws
{
    let f = try SpotlightFixture(files: 1001)
    defer { f.clean() }
    let support = f.root.appendingPathComponent("State")
    let model = try AppModel(support: support)
    model.session = try FilesystemScanner(store: model.store).scan(roots: [
        FilePath(f.root.appendingPathComponent("project"))
    ])
    let before = try Codec.encoder().encode(model.preferences)
    let names = try Metadata.names(f.target).sorted { $0.lexicographicallyPrecedes($1) }
    model.suggestions.classifyAll()
    try await waitForWork(model)
    let finding = try #require(model.suggestions.spotlightFindings().first)
    #expect(finding.path == f.target)
    model.suggestions.reviewSpotlight(finding)
    try await waitForWork(model)
    let context = try #require(model.suggestions.pendingSpotlightReview)
    model.suggestions.recordSpotlight(context, decision: .excluded)
    try await waitForWork(model)
    #expect(model.suggestions.spotlightEvidence(finding).status == .userConfirmed)
    #expect(model.suggestions.spotlightFindings().isEmpty)
    #expect(model.suggestions.spotlightFindings(includeReviewed: true).count == 1)
    #expect(try Codec.encoder().encode(model.preferences) == before)
    #expect(try Metadata.names(f.target).sorted { $0.lexicographicallyPrecedes($1) } == names)
    let reopened = try AppModel(support: support)
    #expect(reopened.suggestions.spotlightHistory.reviews.count == 1)
    model.suggestions.resetSpotlight(finding.path)
    #expect(model.suggestions.spotlightFindings().count == 1)
    #expect(model.suggestions.spotlightHistory.reviews.isEmpty)
    for decision in [SpotlightReviewDecision.keepSearchable, .dismissed] {
        model.suggestions.reviewSpotlight(finding)
        try await waitForWork(model)
        let next = try #require(model.suggestions.pendingSpotlightReview)
        model.suggestions.recordSpotlight(next, decision: decision)
        try await waitForWork(model)
        #expect(model.suggestions.spotlightEvidence(finding).status == .unknown)
        #expect(model.suggestions.spotlightEvidence(finding).decision == decision)
        #expect(model.suggestions.spotlightFindings().isEmpty)
        model.suggestions.resetSpotlight(finding.path)
    }
    #expect(
        (try FileManager.default.attributesOfItem(
            atPath: support.appendingPathComponent("spotlight-reviews.json").path)[.posixPermissions] as? NSNumber)?
            .intValue == 0o600)
    let complete = try #require(model.session)
    model.session?.state = .cancelled
    model.suggestions.classifyAll()
    try await waitForWork(model)
    #expect(model.suggestions.spotlightFindings().isEmpty)
    model.session = complete
    model.suggestions.classifyAll()
    try await waitForWork(model)
    #expect(model.suggestions.spotlightFindings().count == 1)
    model.suggestions.reviewSpotlight(finding)
    try await waitForWork(model)
    let stale = try #require(model.suggestions.pendingSpotlightReview)
    try FileManager.default.moveItem(at: f.target.url, to: f.root.appendingPathComponent("old-target"))
    try FileManager.default.createDirectory(at: f.target.url, withIntermediateDirectories: false)
    model.suggestions.recordSpotlight(stale, decision: .excluded)
    await model.settle()
    #expect(model.suggestions.spotlightHistory.reviews.isEmpty)
    #expect(model.error?.contains("changed") == true)
}

@MainActor @Test func spotlightFindingsRankFileCountsAndOldGenerationReviewsCannotPublish() throws {
    let f = try SpotlightFixture()
    defer { f.clean() }
    let model = try AppModel(support: f.root.appendingPathComponent("State"))
    var smaller = try f.entry(files: 1000)
    let classes = try f.classes()
    let low = try #require(
        RecommendationEngine.findings(entry: smaller, classifications: classes).first {
            $0.kind == SpotlightSuggestions.kind
        })
    smaller.fileCount = 4000
    smaller.id += 1
    smaller.path = smaller.path.appending("more")
    let high = try #require(
        RecommendationEngine.findings(entry: smaller, classifications: classes).first {
            $0.kind == SpotlightSuggestions.kind
        })
    model.suggestions.findings = [low, high]
    #expect(model.suggestions.spotlightFindings().map(\.id) == [high.id, low.id])
    let context = SpotlightReviewContext(entry: try f.entry(), finding: low)
    model.suggestions.pendingSpotlightReview = context
    model.session = ScanSession(id: 8, roots: [f.target], state: .completed)
    model.suggestions.recordSpotlight(context, decision: .excluded)
    #expect(model.suggestions.spotlightHistory.reviews.isEmpty)
    #expect(!model.working)
}

@MainActor @Test func unreadableSpotlightHistoryKeepsExplorerAvailableAndIsNotOverwritten() async throws {
    let f = try SpotlightFixture()
    defer { f.clean() }
    let support = f.root.appendingPathComponent("State")
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let path = support.appendingPathComponent("spotlight-reviews.json")
    let corrupt = Data("{truncated history".utf8)
    try corrupt.write(to: path)
    let model = try AppModel(support: support)
    #expect(model.suggestions.spotlightHistoryError != nil)
    #expect(model.error == nil)
    let entry = try f.entry()
    model.session = ScanSession(id: entry.generation, roots: [f.target], state: .completed)
    let finding = try #require(
        RecommendationEngine.findings(entry: entry, classifications: f.classes()).first {
            $0.kind == SpotlightSuggestions.kind
        })
    let context = SpotlightReviewContext(entry: entry, finding: finding)
    model.suggestions.pendingSpotlightReview = context
    model.suggestions.recordSpotlight(context, decision: .excluded)
    await model.settle()
    #expect(model.error?.contains("unreadable") == true)
    #expect(try Data(contentsOf: path) == corrupt)
    #expect(model.suggestions.spotlightHistory.reviews.isEmpty)
}
