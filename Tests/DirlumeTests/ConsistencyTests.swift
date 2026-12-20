// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import BackupAudit
import Classification
import DirlumeCore
import Foundation
import Reporting
import Testing

@testable import DirlumeApp

@Test func appAndCLIShareTheClassificationKind() throws {
    let packVersion = try Classifier().packVersion
    #expect(Versions.current.rules == packVersion)
    let kind = AnalysisKind.classification(bindings: [], locations: .current)
    #expect(kind.hasPrefix("classification:" + packVersion + ":"))
    #expect(Preferences().classificationKind == kind)
    let root = FilePath("/private/tmp/dirlume-kind-fixture")
    // The CLI creates bindings with fresh identifiers on every run.
    let first = CacheBinding(
        root: root, family: "uv", provenance: "Explicit CLI binding for uv.cache", ruleID: "uv.cache")
    let second = CacheBinding(
        root: root, family: "uv", provenance: "Explicit CLI binding for uv.cache", ruleID: "uv.cache")
    #expect(
        AnalysisKind.classification(bindings: [first], locations: nil)
            == AnalysisKind.classification(bindings: [second], locations: nil))
    #expect(AnalysisKind.classification(bindings: [first], locations: nil) != kind)
    #expect(AnalysisKind.classification(bindings: [], locations: nil) != kind)
    #expect(AnalysisKind.classification(packVersion: "0.0.0", bindings: [], locations: .current) != kind)
}

@Test func projectContextEvidenceListsOnlyOwnerMarkers() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("project/package.json", "{\"name\":\"fixture\"}")
    try f.file("project/turbo.json", "{}")
    try f.file("project/tax-return-2026-private.pdf", "secret")
    try f.file("project/Unrelated.csproj.bak", "secret")
    try f.file("project/node_modules/.package-lock.json", "{}")
    try f.file("project/.turbo/cache/key.tar.zst", "data")
    let c = try Classifier(locations: nil)
    let dependencies = c.classify(try entry(f.path("project/node_modules")))
    let turbo = c.classify(try entry(f.path("project/.turbo/cache")))
    #expect(dependencies.map(\.id) == ["js.dependencies"])
    // Rule-specific markers outside the boundary list still satisfy "all" matching.
    #expect(turbo.map(\.id) == ["js.turbo"])
    for evidence in (dependencies + turbo).flatMap(\.evidence) {
        #expect(!evidence.contains("tax-return"))
        #expect(!evidence.contains("Unrelated"))
        #expect(!evidence.contains("node_modules"))
    }
    let context = try #require(dependencies.first?.evidence.first { $0.hasPrefix("Context: ") })
    #expect(Set(context.dropFirst(9).components(separatedBy: ", ")) == ["package.json", "turbo.json"])
    let report = String(
        decoding: try Codec.encoder().encode(
            ReportBuilder(redact: true).item(try entry(f.path("project/node_modules")), classifications: dependencies)),
        as: UTF8.self)
    #expect(!report.contains("tax-return"))
}

@Test func directoryNamesHonourTheirLimit() throws {
    let f = try Fixture()
    defer { f.clean() }
    for n in 0..<5 { try f.file("wide/file-\(n)") }
    let wide = f.path("wide")
    let partial = try Metadata.listing(wide, limit: 3)
    #expect(partial.names.count == 3 && !partial.complete)
    let exact = try Metadata.listing(wide, limit: 5)
    #expect(exact.names.count == 5 && exact.complete)
    #expect(throws: DirlumeError.self) { _ = try Metadata.names(wide, limit: 4) }
    #expect(try Metadata.names(wide, limit: 5).count == 5)
}

@Test func unreadableJournalRecordsAreReportedWithoutBlockingActions() throws {
    let f = try Fixture()
    defer { f.clean() }
    let a = try f.file("data/a", "a")
    let b = try f.file("data/b", "b")
    let builder = PlanBuilder(protectedRoots: [f.path("state")])
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    let cancelled = Cancellation()
    cancelled.cancel()
    let first = try builder.trash(entries: [entry(a)], generation: 1)
    let corrupt = try #require(
        try executor.execute(first, reviewDigest: first.reviewDigest, cancellation: cancelled).first)
    try Data("not json".utf8).write(to: executor.journalRoot.appending(corrupt.id.uuidString + ".json").url)
    let second = try builder.trash(entries: [entry(b)], generation: 1)
    #expect(
        try executor.execute(second, reviewDigest: second.reviewDigest, cancellation: cancelled).map(\.phase) == [
            .cancelled
        ])
    #expect(try executor.reconcile().isEmpty)
    var journal = try executor.journal()
    #expect(journal.records.map(\.plan.id) == [second.id])
    #expect(journal.unreadable.map(\.recordID) == [corrupt.id])
    // The unreadable attempt remains single-use.
    #expect(throws: DirlumeError.self) { _ = try executor.execute(first, reviewDigest: first.reviewDigest) }
    // Its private stage cannot be selected even though the plan that registered it is unreadable.
    let staged = try f.file("data/.dirlume-stage-\(corrupt.id.uuidString)/item", "held")
    let third = try builder.trash(entries: [entry(staged)], generation: 1)
    let refused = try #require(try executor.execute(third, reviewDigest: third.reviewDigest).first)
    #expect(refused.phase == .refused)
    #expect(FileManager.default.fileExists(atPath: staged.display))
    // Nor can a folder that contains it.
    let parent = try builder.trash(entries: [entry(f.path("data"))], generation: 1)
    let parentRefused = try #require(try executor.execute(parent, reviewDigest: parent.reviewDigest).first)
    #expect(parentRefused.phase == .refused)
    #expect(FileManager.default.fileExists(atPath: staged.display))
    // A missing plan file is reported with its plan identity.
    try FileManager.default.removeItem(
        at: executor.journalRoot.appending("Plans").appending(second.id.uuidString + ".json").url)
    journal = try executor.journal()
    #expect(journal.unreadable.contains { $0.planID == second.id })
    #expect(!journal.records.contains { $0.plan.id == second.id })
    // Complete-history callers (display, scan retention) fail closed while records are unreadable.
    #expect(throws: DirlumeError.self) { _ = try executor.records() }
    #expect(
        Set(try executor.recoveryRoots()) == [third.operations[0].staging!.parent, parent.operations[0].staging!.parent])
}

private final class ProductLocator {}

@Test func cliRejectsInvalidNumericOptions() throws {
    let cli = Bundle(for: ProductLocator.self).bundleURL.deletingLastPathComponent().appendingPathComponent(
        "dirlume-cli")
    try #require(FileManager.default.isExecutableFile(atPath: cli.path))
    let f = try Fixture()
    defer { f.clean() }
    let database = f.path("index.sqlite").display
    for arguments in [
        ["list", "--database", database, "--limit", "lots"],
        ["list", "--database", database, "--limit", "100000"],
        ["list", "--database", database, "--parent", "-1"],
        ["issues", "--database", database, "--generation", "latest"],
        ["benchmark", "--database", database, "--count", "1e6"],
        ["scan", "--database", database, "-t", "64", "/private/tmp"],
        ["list", "--database", database, "--limit"],
    ] {
        let result = try ProcessRunner.run(executable: cli, arguments: arguments)
        #expect(result.exitCode == 2, "\(arguments)")
        #expect(String(decoding: result.stderr, as: UTF8.self).contains("dirlume help"))
        #expect(result.stdout.isEmpty)
    }
    #expect(!FileManager.default.fileExists(atPath: database))
}
