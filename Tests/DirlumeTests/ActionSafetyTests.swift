// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import Darwin
import DirlumeCore
import Foundation
import Testing

@Test func stalePlanAndRetainedReplacementAreRefused() throws {
    let f = try Fixture()
    defer { f.clean() }
    let a = try f.file("data/a", "same")
    let kept = try f.file("data/kept", "same")
    let builder = PlanBuilder(protectedRoots: [f.path("state")])
    let plan = try builder.trash(entries: [entry(a)], retained: [entry(kept)], generation: 1)
    try Data("DIFF".utf8).write(to: kept.url)
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    let records = try executor.execute(plan, reviewDigest: plan.reviewDigest)
    #expect(records[0].phase == .refused)
    #expect(FileManager.default.fileExists(atPath: a.display))
    #expect(throws: DirlumeError.self) { _ = try executor.execute(plan, reviewDigest: plan.reviewDigest) }
}

@Test func planRejectsProtectedStateHardlinksAndNewDescendants() throws {
    let f = try Fixture()
    defer { f.clean() }
    let directory = try f.directory("data")
    let a = try f.file("data/a", "x")
    let builder = PlanBuilder(protectedRoots: [f.path("state")])
    #expect(throws: DirlumeError.self) { _ = try builder.trash(entries: [entry(FilePath(f.root))], generation: 1) }
    let plan = try builder.trash(entries: [entry(directory)], generation: 1)
    try f.file("data/appeared-after-preview", "new")
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    #expect(try executor.execute(plan, reviewDigest: plan.reviewDigest)[0].phase == .refused)
    let alias = f.path("alias")
    #expect(a.withCString { src in alias.withCString { link(src, $0) } } == 0)
    #expect(throws: DirlumeError.self) { _ = try builder.trash(entries: [entry(a)], generation: 1) }
}

@Test(.enabled(if: hasTrashReadAccess)) func nativeTrashRecoveryIsExclusiveAndReviewBound() throws {
    let f = try Fixture()
    defer { f.clean() }
    let a = try f.file("data/owned-trash-fixture", "recover me")
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    let plan = try PlanBuilder(protectedRoots: [f.path("state")]).trash(entries: [entry(a)], generation: 1)
    #expect(throws: DirlumeError.self) { _ = try executor.execute(plan, reviewDigest: "wrong") }
    let results = try executor.execute(plan, reviewDigest: plan.reviewDigest)
    let record = try #require(results.first)
    #expect(record.phase == .completed)
    guard record.phase == .completed else { return }
    try f.file("data/owned-trash-fixture", "collision")
    #expect(throws: DirlumeError.self) { _ = try executor.restore(recordID: record.id) }
    #expect(try String(contentsOf: a.url, encoding: .utf8) == "collision")
    try FileManager.default.removeItem(at: a.url)
    #expect(try executor.restore(recordID: record.id).phase == .restored)
    #expect(try String(contentsOf: a.url, encoding: .utf8) == "recover me")
}

@Test func interruptedCaptureIsHeldAndRegisteredRecoveryCannotBeCapturedAgain() throws {
    let f = try Fixture()
    defer { f.clean() }
    let path = try f.file("data/owned", "reviewed")
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    let plan = try PlanBuilder(protectedRoots: [f.path("state")]).trash(entries: [entry(path)], generation: 1)
    let op = try #require(plan.operations.first)
    let stage = try #require(op.staging)
    try FileManager.default.createDirectory(
        at: stage.parent.url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    #expect(path.withCString { src in stage.withCString { renamex_np(src, $0, UInt32(RENAME_EXCL)) } } == 0)
    let record = ExecutionRecord(
        id: op.id, plan: plan, operationID: op.id, phase: .capturing,
        message: "Interrupted after capture and before result", capturedToken: try Metadata.token(stage))
    try Codec.encoder().encode(record).write(to: f.path("state/journal/" + record.id.uuidString + ".json").url)
    let reconciled = try executor.reconcile()
    #expect(reconciled.first?.phase == .held)
    #expect(FileManager.default.fileExists(atPath: stage.display))
    let dangerous = try PlanBuilder(protectedRoots: []).trash(entries: [entry(stage.parent)], generation: 1)
    #expect(try executor.execute(dangerous, reviewDigest: dangerous.reviewDigest).first?.phase == .refused)
    #expect(try executor.restore(recordID: record.id).phase == .restored)
    #expect(try String(contentsOf: path.url, encoding: .utf8) == "reviewed")
}

@Test func interruptedFinalTrashWithoutLocationRemainsUnknownAndIsNotReplayed() throws {
    let f = try Fixture()
    defer { f.clean() }
    let path = try f.file("data/owned", "preserve")
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    let plan = try PlanBuilder(protectedRoots: []).trash(entries: [entry(path)], generation: 1)
    let op = try #require(plan.operations.first)
    let unrecorded = f.path("unrecorded-owned-location")
    try FileManager.default.moveItem(at: path.url, to: unrecorded.url)
    let record = ExecutionRecord(
        id: op.id, plan: plan, operationID: op.id, phase: .trashing, message: "Native result location was not persisted"
    )
    try Codec.encoder().encode(record).write(to: f.path("state/journal/" + record.id.uuidString + ".json").url)
    #expect(try executor.reconcile().first?.phase == .outcomeUnknown)
    #expect(try String(contentsOf: unrecorded.url, encoding: .utf8) == "preserve")
    #expect(try executor.reconcile().isEmpty)
}

@Test func processTimeoutAndOutputBounds() throws {
    let result = try ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["2"], timeout: 0.05)
    #expect(result.timedOut)
    #expect(!result.complete)
    let result2 = try ProcessRunner.run(
        executable: URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["123456789"], outputLimit: 3)
    #expect(result2.stdout == Data("123".utf8))
    #expect(result2.truncated)
    #expect(!result2.complete)
}
