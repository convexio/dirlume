// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import DirlumeCore
import FilesystemIndex
import Foundation
import Testing

@testable import DirlumeApp

@MainActor @Test func completedScanWithLocalWarningsReplacesThePreviousScan() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/observed", "owned data")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    let prior = try FilesystemScanner(store: model.store).scan(roots: [root])
    model.sessions = try model.store.sessions()
    model.session = prior
    // One inaccessible root and one useful root deterministically model a partial collection.
    model.scanner.scan([root, f.path("unavailable")])
    await model.settle()
    let current = try #require(model.session)
    #expect(current.state == .completed && current.errors == 1)
    #expect(current.id != prior.id && !model.usingCachedResults)
    #expect(current.statistics?.totalsFinalized == true)
    // Unreadable items are reported by the explorer status line and Scan Details rather than a banner;
    // the new scan stays displayed with its warning count intact.
    #expect(model.scanner.startupNotice == nil)
    #expect(model.error == nil)
    model.scanner.reviewScanDetails()
    await model.settle()
    #expect(model.scanner.showScanIssues)
    #expect(model.scanner.scanIssues.map(\.path) == [f.path("unavailable")])
    var unavailable = current
    unavailable.entries = Int64(unavailable.roots.count)
    #expect(!ScanController.usableCache(unavailable))
    unavailable = current
    unavailable.state = .cancelled
    #expect(!ScanController.usableCache(unavailable))
}

@Test func nativeWalkAndIssueDetailsPreserveOverridesAndDeletedGenerations() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let directory = try f.directory("data/nested")
    let file = try f.file("data/nested/file", "owned data")
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [root])
    var walked: [FileEntry] = []
    try store.walk(generation: scan.id, kind: .directory) { walked.append($0) }
    #expect(Set(walked.map(\.path)) == Set([root, directory]))
    #expect(walked.map(\.id) == walked.map(\.id).sorted())
    #expect(try store.collectionIssues(generation: scan.id).isEmpty)
    let observed = try #require(try store.entry(path: file, generation: scan.id))
    try store.setError(id: observed.id, "Owned issue annotation")
    let issue = try #require(try store.collectionIssues(generation: scan.id, limit: 1).first)
    #expect(issue.path == file && issue.error == "Owned issue annotation")
    var annotated: [FileEntry] = []
    try store.walk(generation: scan.id) { annotated.append($0) }
    #expect(annotated.count == 3 && annotated.first(where: { $0.id == observed.id })?.error == issue.error)
    var included: [FileEntry] = []
    var skipped: [Int64] = []
    try store.walk(
        generation: scan.id, includingPaths: { $0 == file }, skipped: { skipped.append($0) },
        {
            included.append($0)
        })
    #expect(included.map(\.path) == [file] && included.first?.error == issue.error)
    #expect(skipped.count == 2)
    #expect(scan.performance?.checkpointCount == 0)
    #expect(ScanOptions().checkpointInterval == 60)
    try store.deleteGeneration(scan.id)
    #expect(try store.collectionIssues(generation: scan.id).isEmpty)
    var removed: [FileEntry] = []
    try store.walk(generation: scan.id) { removed.append($0) }
    #expect(removed.isEmpty)
}

@Test func candidatePrefilterKeepsProjectAndCustomGlobalRoles() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("project/package.json", "{}")
    try f.file("project/node_modules/.package-lock.json", "{}")
    let uv = try managedUV(f, "custom/cache-with-arbitrary-name")
    let classifier = try Classifier(
        bindings: [.init(root: uv, family: "uv", provenance: "Owned fixture", ruleID: "uv.cache")], locations: nil)
    for path in [f.path("project/node_modules"), uv] {
        #expect(classifier.isCandidate(path))
        #expect(!classifier.classify(try entry(path)).isEmpty)
    }
    #expect(!classifier.isCandidate(f.path("ordinary")))
    #expect(!classifier.isCandidate(f.path("custom")))
    let legacy = try Classifier(
        bindings: [.init(root: uv.parent, family: "uv", provenance: "Legacy parent")], locations: nil)
    #expect(legacy.isCandidate(uv.parent.appending("uv")))
}

@MainActor @Test func completedScanSurvivesRetentionMaintenanceFailure() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file", "owned content")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    let prior = try FilesystemScanner(store: model.store).scan(roots: [root])
    model.session = prior
    model.sessions = try model.store.sessions()
    try Data("invalid owned receipt".utf8).write(to: model.support.appendingPathComponent("Journal/invalid.json"))
    model.scanner.scan([root])
    await model.settle()
    #expect(model.session?.id != prior.id && model.session?.state == .completed)
    #expect(!model.usingCachedResults && model.error == nil)
    #expect(model.scanner.startupNotice?.contains("Older cached results could not be removed") == true)
    #expect(try model.store.sessions().contains { $0.id == prior.id })
}

@Test func optimizedMarkerLookupPreservesWildcardProjectContext() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("dotnet/Projekt ü.csproj", "<Project></Project>")
    try f.file("dotnet/obj/project.assets.json", "{}")
    let classifier = try Classifier(locations: nil)
    let object = try entry(f.path("dotnet/obj"))
    #expect(classifier.classify(object).map(\.id) == ["dotnet.obj"])
    try f.file("outer/pyproject.toml", "[project]\nname='fixture'")
    try f.file("outer/nested/Other.fsproj", "malformed")
    try f.file("outer/nested/.ruff_cache/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
    #expect(classifier.classify(try entry(f.path("outer/nested/.ruff_cache"))).isEmpty)
}
