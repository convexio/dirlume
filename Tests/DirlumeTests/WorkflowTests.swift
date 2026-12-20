// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import BackupAudit
import Darwin
import DirlumeCore
import DuplicateAnalysis
import FilesystemIndex
import Foundation
import Testing

@testable import DirlumeApp

@MainActor @Test func upgradingAnIndexWithoutPreferencesPreservesItsHistory() throws {
    let f = try Fixture()
    defer { f.clean() }
    let support = f.root.appendingPathComponent("state")
    let fresh = try AppModel(support: support)
    #expect(fresh.preferences.scanRetention == 1)
    let root = try f.directory("data")
    try f.file("data/file")
    _ = try FilesystemScanner(store: fresh.store).scan(roots: [root])
    let upgraded = try AppModel(support: support)
    #expect(upgraded.preferences.scanRetention == 0)
    #expect(try upgraded.store.sessions().count == 1)
}

@Test func nativeRowPathsHaveWorkingParentsAndPolicyTraversal() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let file = try f.file("data/nested/file", "content")
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [root])
    let observed = try #require(try store.entry(path: file, generation: scan.id))
    #expect(observed.path.bytes.startIndex == 0)
    #expect(observed.path.parent == f.path("data/nested"))
    #expect(observed.path.parent.parent == root)
    #expect(TimeMachineAudit.policy(observed.path).state != .unknown)
    let sliced = Data("padding/path/to/file".utf8).suffix(13)
    #expect(sliced.startIndex > 0)
    #expect(FilePath(bytes: sliced).parent == FilePath("/path/to"))
}

@Test(.enabled(if: hasTrashReadAccess)) func nativeScannedEntryCanBeReviewedTrashedAndRestoredWithItsForks() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let file = try f.file("data/owned-native-über-🧪.txt", "native content")
    try fork(file, "native resource fork")
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [root])
    let observed = try #require(try store.entry(path: file, generation: scan.id))
    #expect(observed.metadataDetailsComplete == false)
    let captured = try Metadata.token(file)
    let plan: ActionPlan
    do {
        plan = try PlanBuilder(protectedRoots: [f.path("state")]).trash(entries: [observed], generation: scan.id)
    } catch { throw DirlumeError.message("Native fixture plan: " + error.localizedDescription) }
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    let result = try #require(try executor.execute(plan, reviewDigest: plan.reviewDigest).first)
    #expect(result.phase == .completed)
    guard result.phase == .completed else { return }
    #expect(try executor.restore(recordID: result.id).phase == .restored)
    // The item briefly lived in the indexed ~/.Trash. An external importer (Spotlight) may still read it
    // and reset its access time afterwards, which changes ctime at an arbitrary moment; ContentHasher
    // correctly refuses to hash across such a concurrent change. Compare identity and both forks directly.
    #expect(try Metadata.token(file).sameObject(captured))
    #expect(try Data(contentsOf: file.url) == Data("native content".utf8))
    #expect(try resourceFork(file) == Data("native resource fork".utf8))
}

@Test func interruptedCaptureWithoutResultTokenCanRestoreButReplacementCannot() throws {
    for replacement in [false, true] {
        let f = try Fixture()
        defer { f.clean() }
        let path = try f.file("data/owned", "reviewed")
        let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
        let plan = try PlanBuilder(protectedRoots: [f.path("state")]).trash(entries: [entry(path)], generation: 1)
        let op = try #require(plan.operations.first)
        let stage = try #require(op.staging)
        try FileManager.default.createDirectory(
            at: stage.parent.url, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let record = ExecutionRecord(
            id: op.id, plan: plan, operationID: op.id,
            phase: .capturing, message: "Persisted before capture; no result token yet")
        try Codec.encoder().encode(record).write(to: f.path("state/journal/" + record.id.uuidString + ".json").url)
        if replacement {
            try FileManager.default.moveItem(at: path.url, to: f.path("reviewed-original").url)
            try f.file("data/owned", "unexpected replacement")
        }
        #expect(path.withCString { src in stage.withCString { renamex_np(src, $0, UInt32(RENAME_EXCL)) } } == 0)
        let reconciled = try #require(try executor.reconcile().first)
        #expect(reconciled.phase == .held)
        if replacement {
            #expect(reconciled.capturedToken == nil)
            #expect(throws: DirlumeError.self) { _ = try executor.restore(recordID: record.id) }
            #expect(try String(contentsOf: stage.url, encoding: .utf8) == "unexpected replacement")
        } else {
            #expect(reconciled.capturedToken != nil)
            #expect(
                try ActionExecutor(journalRoot: executor.journalRoot).restore(recordID: record.id).phase == .restored)
            #expect(try String(contentsOf: path.url, encoding: .utf8) == "reviewed")
        }
    }
}

@MainActor func waitForWork(_ model: AppModel) async throws {
    await model.settle()
    try #require(!model.working && !model.scanner.scanning)
    #expect(model.error == nil)
}

@MainActor @Test func inspectorFlagsFilesChangedSinceScan() async throws {
    for native in [false, true] {
        let f = try Fixture()
        defer { f.clean() }
        let root = try f.directory("data")
        let file = try f.file("data/file", "original")
        let model = try AppModel(support: f.root.appendingPathComponent("state"))
        let session = try FilesystemScanner(store: model.store).scan(
            roots: [root], options: ScanOptions(preferNativeBulk: native))
        model.session = session
        let observed = try #require(try model.store.entry(path: file, generation: session.id))
        model.browser.entries = [observed]
        model.browser.selected = [observed.id]
        await model.inspectSelection()
        #expect(model.inspector.inspected?.error == nil)
        try Data("changed!".utf8).write(to: file.url)
        await model.inspectSelection()
        #expect(model.inspector.inspected?.error?.contains("changed") == true)
    }
}

@MainActor @Test func newGenerationClearsEvidenceAndPagesStayBounded() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let firstRoot = try f.directory("first")
    _ = try f.file("first/a", "same")
    _ = try f.file("first/b", "same")
    let secondRoot = try f.directory("second")
    for n in 0..<451 { try f.file("second/file-\(n)", "content") }
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    let first = try FilesystemScanner(store: model.store).scan(roots: [firstRoot])
    model.session = first
    model.duplicates.result = try IndexedDuplicateAnalyzer.analyze(store: model.store, generation: first.id)
    #expect(model.duplicates.result?.groups.count == 1)
    let old = try #require(model.duplicates.result?.groups.first?.members.first?.entry)
    model.scanner.scan([secondRoot])
    try await waitForWork(model)
    #expect(model.duplicates.result == nil)
    // The single scanned folder opens directly; its first keyset page is listed.
    try #require(model.browser.currentDirectory?.path == secondRoot)
    try #require(model.browser.entries.count == 200)
    let firstIDs = model.browser.entries.map(\.id)
    // Scrolling appends pages until the folder is exhausted.
    await model.browser.loadMore()
    #expect(model.browser.entries.count == 400)
    #expect(Array(model.browser.entries.prefix(200).map(\.id)) == firstIDs)
    #expect(Set(firstIDs).isDisjoint(with: model.browser.entries.suffix(200).map(\.id)))
    await model.browser.loadMore()
    #expect(model.browser.entries.count == 451 && model.browser.nextCursor == nil)
    await model.browser.loadMore()
    #expect(model.browser.entries.count == 451)
    model.activity.planTrash([old])
    #expect(model.activity.pendingPlan == nil)
    #expect(model.error?.contains("current generation") == true)
}

/// The detached work announces its start through an async stream, so the test awaits it without
/// blocking the main actor the operation needs; the work then blocks until the test releases it.
final class WorkflowGate: Sendable {
    let (started, didStart) = AsyncStream.makeStream(of: Void.self)
    let released = DispatchSemaphore(value: 0)
}
@MainActor @Test func previousGenerationCompletionCannotPublishIntoCurrentWorkspace() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.session = ScanSession(id: 1, roots: [f.path("first")])
    let gate = WorkflowGate()
    model.perform(
        "Old analysis",
        work: { _ in
            gate.didStart.yield()
            guard gate.released.wait(timeout: .now() + 5) == .success else { throw CancellationError() }
            return "outdated completion"
        }, completion: { model.status = $0 })
    for await _ in gate.started { break }
    model.session = ScanSession(id: 2, roots: [f.path("second")])
    gate.released.signal()
    try await waitForWork(model)
    #expect(model.status != "outdated completion")
}

@Test func compactJournalSharesPlanAndRejectsOversizedOrMixedGenerationSelections() throws {
    let f = try Fixture()
    defer { f.clean() }
    var entries: [FileEntry] = []
    for n in 0..<8 { entries.append(try entry(f.file("data/file-\(n)"))) }
    let builder = PlanBuilder(protectedRoots: [])
    #expect(throws: DirlumeError.self) { _ = try builder.trash(entries: entries, generation: 2) }
    let plan = try builder.trash(entries: entries, generation: 1)
    var oversized = plan
    oversized.operations = Array(repeating: plan.operations[0], count: 257)
    #expect(throws: DirlumeError.self) { try oversized.validateLimits() }
    let cancel = Cancellation()
    cancel.cancel()
    let executor = try ActionExecutor(journalRoot: f.path("state/journal"))
    let records = try executor.execute(plan, reviewDigest: plan.reviewDigest, cancellation: cancel)
    #expect(records.count == entries.count)
    #expect(try Metadata.names(executor.journalRoot.appending("Plans")).count == 1)
    let bytes = try Data(contentsOf: executor.journalRoot.appending(records[0].id.uuidString + ".json").url)
    let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(json["plan"] == nil)
    #expect(json["planID"] != nil)
    #expect(bytes.count < 4096)
    #expect(try ActionExecutor(journalRoot: executor.journalRoot).records().count == entries.count)
    var changed = plan
    changed.assumptions.append("Altered after review")
    try Codec.encoder().encode(changed).write(
        to: executor.journalRoot.appending("Plans").appending(plan.id.uuidString + ".json").url)
    #expect(throws: DirlumeError.self) { _ = try executor.records() }
    let journal = try executor.journal()
    #expect(journal.records.isEmpty)
    #expect(journal.unreadable.count == entries.count)
    #expect(journal.unreadable.allSatisfy { $0.planID == plan.id })
}
