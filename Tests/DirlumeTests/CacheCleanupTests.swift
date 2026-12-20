// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Recommendations
import Testing

@testable import DirlumeApp

@Test func conventionalCacheDiscoveryRequiresStructureAndKeepsStateBoundaries() throws {
    let f = try Fixture()
    defer { f.clean() }
    let userHome = try f.directory("home")
    let locations = CacheLocations(userHome: userHome)
    let downloads = try f.directory("home/Library/Caches/Homebrew/downloads")
    let name = String(repeating: "a", count: 64) + "--package--1.0.bottle.tar.gz"
    try f.file("home/Library/Caches/Homebrew/downloads/" + name)
    try f.file("unrelated/Homebrew/downloads/" + name)
    let classifier = try Classifier(locations: locations)
    #expect(classifier.classify(try entry(downloads)).map(\.id) == ["homebrew.downloads"])
    #expect(classifier.classify(try entry(downloads.parent)).isEmpty)
    #expect(classifier.classify(try entry(userHome)).isEmpty)
    #expect(classifier.classify(try entry(f.path("unrelated/Homebrew/downloads"))).isEmpty)
    #expect(try Classifier(locations: nil).classify(entry(downloads)).isEmpty)
    #expect(locations.fingerprint == CacheLocations(userHome: userHome).fingerprint)
    #expect(
        locations.fingerprint == CacheLocations(userHome: userHome, environment: ["UNRELATED": "changed"]).fingerprint)
    let changed = CacheLocations(
        userHome: userHome, environment: ["HOMEBREW_CACHE": f.path("custom").display, "GOCACHE": "off"])
    #expect(changed.fingerprint != locations.fingerprint)
    #expect(changed.bindings.first(where: { $0.ruleID == "homebrew.downloads" })?.root == f.path("custom/downloads"))
    #expect(!changed.bindings.contains { $0.ruleID == "go.build" })
    #expect(try Classifier().packVersion == Versions.current.rules)
}

@Test func homebrewRuleRejectsIncompleteKeysDirectoriesAndLinks() throws {
    let f = try Fixture()
    defer { f.clean() }
    let cache = try f.directory("cache/downloads")
    let classifier = try Classifier(
        bindings: [.init(root: cache, family: "homebrew", provenance: "fixture", ruleID: "homebrew.downloads")],
        locations: nil)
    try f.file("cache/downloads/" + String(repeating: "g", count: 64) + "--package.tar.gz")
    try f.file("cache/downloads/" + String(repeating: "a", count: 64) + "--package.tar.gz.incomplete")
    _ = try f.directory("cache/" + String(repeating: "b", count: 64) + "--directory")
    let payload = try f.file("outside/package.tar.gz")
    let linkPath = cache.appending(String(repeating: "c", count: 64) + "--package.tar.gz")
    #expect(payload.withCString { src in linkPath.withCString { symlink(src, $0) } } == 0)
    #expect(classifier.classify(try entry(cache)).isEmpty)
    try f.file("cache/downloads/" + String(repeating: "d", count: 64) + "--package.tar.gz")
    #expect(classifier.classify(try entry(cache)).map(\.id) == ["homebrew.downloads"])
}

@Test func homebrewPreviewUsesOnlyDryRunAndCopiedCommandPreservesItsEnvironment() throws {
    let f = try Fixture()
    defer { f.clean() }
    let cache = try f.directory("cache with ' quote")
    let executable = try f.file(
        "brew with ' quote",
        "#!/bin/sh\n/usr/bin/printf '%s\\n' \"$@\" \"$HOMEBREW_CACHE\" \"$HOMEBREW_NO_AUTOREMOVE\"\n")
    #expect(executable.withCString { chmod($0, 0o700) } == 0)
    let preview = try HomebrewCleanup.preview(executable: executable, cache: cache)
    #expect(preview.complete)
    #expect(preview.stdout == "cleanup\n--dry-run\n" + cache.display + "\n1\n")
    #expect(!preview.cleanupCommand.hasSuffix(" --dry-run"))
    #expect(preview.previewCommand == preview.cleanupCommand + " --dry-run")
    let copied = try ProcessRunner.run(
        executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", preview.previewCommand])
    #expect(copied.complete && String(decoding: copied.stdout, as: UTF8.self) == preview.stdout)
    #expect(
        preview.scope.contains("old installed versions") && preview.scope.contains("without Dirlume Trash recovery"))
}

@MainActor @Test func homebrewAppReviewRequiresFreshEvidenceAndBatchesAllAnalysisRows() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let cache = try f.directory("cache")
    let downloads = try f.directory("cache/downloads")
    try f.file("cache/downloads/" + String(repeating: "a", count: 64) + "--package.tar.gz")
    for i in 0..<260 { _ = try f.directory("cache/other-\(i)") }
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.preferences.bindings = [
        .init(root: downloads, family: "homebrew", provenance: "fixture", ruleID: "homebrew.downloads")
    ]
    let scan = try FilesystemScanner(store: model.store).scan(roots: [cache])
    model.session = scan
    model.suggestions.classifyAll()
    try await waitForWork(model)
    let observed = try #require(try model.store.entry(path: downloads, generation: scan.id))
    #expect(model.suggestions.findings.contains { $0.ruleIDs.contains("homebrew.downloads") })
    for path in [cache, f.path("cache/other-259")] {
        let e = try #require(try model.store.entry(path: path, generation: scan.id))
        let c = try model.store.analysis(
            [ClassificationEvidence].self, generation: scan.id, entry: e.id, kind: model.preferences.classificationKind)
        #expect(c != nil)
    }
    model.suggestions.reviewHomebrew(observed)
    try await waitForWork(model)
    #expect(model.suggestions.pendingHomebrewReview?.cache == cache)
    model.invalidateEvidence()
    #expect(model.suggestions.pendingHomebrewReview == nil)
    model.usingCachedResults = true
    model.suggestions.reviewHomebrew(observed)
    #expect(model.suggestions.pendingHomebrewReview == nil)
    model.usingCachedResults = false
    try f.file("cache/downloads/changed")
    model.suggestions.reviewHomebrew(observed)
    await model.settle()
    #expect(!model.working)
    #expect(model.suggestions.pendingHomebrewReview == nil && model.error != nil)
}
