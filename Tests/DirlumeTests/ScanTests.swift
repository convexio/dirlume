// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Reporting
import Testing

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ScanProgress] = []
    func append(_ value: ScanProgress) { lock.withLock { values.append(value) } }
    var snapshots: [ScanProgress] { lock.withLock { values } }
}

@Test func parallelScanMatchesSerialAcrossWideDeepAndLinkedTrees() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    for directory in 0..<32 {
        for file in 0..<24 { try f.file("data/d\(directory)/file\(file)", String(repeating: "x", count: file + 1)) }
    }
    try f.file("data/deep/a/b/c/d/e/f/g/h/i/j/file", "deep")
    let linked = try f.file("data/d0/forked", "fork data")
    try fork(linked, "resource fork")
    for directory in 1...4 {
        #expect(linked.withCString { src in f.path("data/d\(directory)/alias").withCString { link(src, $0) } } == 0)
    }
    // APFS refuses invalid UTF-8 names; a newline still exercises raw enumeration
    // without routing the name through URL or display-string normalization.
    let raw = root.appending(Data([0x66, 0x0a, 0x65]))
    let fd = raw.withCString { open($0, O_CREAT | O_WRONLY | O_EXCL, 0o600) }
    #expect(fd >= 0)
    close(fd)
    #expect(f.path("data/d0").withCString { src in f.path("data/symlink").withCString { symlink(src, $0) } } == 0)
    var stores: [IndexStore] = []
    var sessions: [ScanSession] = []
    for workers in [1, 12] {
        let store = try IndexStore(path: f.root.appendingPathComponent("state\(workers)/index.sqlite"))
        sessions.append(
            try FilesystemScanner(store: store).scan(
                roots: [root, f.path("data/d0")], options: ScanOptions(workers: workers)))
        stores.append(store)
    }
    #expect(sessions.allSatisfy { $0.state == .completed && $0.errors == 0 })
    #expect(sessions[0].statistics == sessions[1].statistics)
    #expect(try stores[0].totals(generation: sessions[0].id) == stores[1].totals(generation: sessions[1].id))
    var paths: [Set<FilePath>] = []
    for (store, session) in zip(stores, sessions) {
        var entries: [FileEntry] = []
        try store.walk(generation: session.id) { entries.append($0) }
        #expect(entries.count == session.entries)
        #expect(Set(entries.map(\.id)).count == entries.count)
        let ids = Set(entries.map(\.id))
        #expect(entries.allSatisfy { $0.parentID == nil || ids.contains($0.parentID!) })
        #expect(entries.filter { !$0.ownsObject }.count == 4)
        #expect(entries.contains { $0.path == raw })
        paths.append(Set(entries.map(\.path)))
    }
    #expect(paths[0] == paths[1])
}

@Test func scanProgressIsMonotonicAndFinalBytesReconcileHardlinks() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let a = try f.file("data/a", "12345")
    try fork(a, "resource")
    #expect(a.withCString { src in f.path("data/alias").withCString { link(src, $0) } } == 0)
    try f.file("data/sub/b", "abc")
    let log = ProgressLog()
    let session = try FilesystemScanner(store: f.store()).scan(roots: [root], options: ScanOptions(workers: 12)) {
        log.append($0)
    }
    let snapshots = log.snapshots
    #expect(snapshots.first?.phase == .scanning)
    #expect(snapshots.last?.phase == .finished)
    #expect(
        snapshots.filter { $0.phase == .finalizing }.map(\.detail) == [
            "Reconciling hard links", "Summing directory totals",
        ])
    for (a, b) in zip(snapshots, snapshots.dropFirst()) {
        #expect(a.session.entries <= b.session.entries)
        #expect(a.elapsed <= b.elapsed)
        #expect(a.session.statistics!.files <= b.session.statistics!.files)
        if b.phase != .finished {
            #expect(a.session.statistics!.allocatedBytes <= b.session.statistics!.allocatedBytes)
        }
    }
    let before = try #require(snapshots.first { $0.phase == .finalizing }?.session.statistics)
    let final = try #require(session.statistics)
    #expect(before.logicalBytes == 29)
    #expect(final.logicalBytes == 16)
    #expect(final.dataBytes == 8)
    #expect(final.files == 3)
    #expect(final.directories == 2)
    #expect(final.uniqueFiles == 2)
    #expect(final.totalsFinalized)
    #expect(!before.totalsFinalized)
}

@Test func cancellationDuringFinalizationRollsBackAndKeepsObservedEntries() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let a = try f.file("data/a", "12345")
    #expect(a.withCString { src in f.path("data/alias").withCString { link(src, $0) } } == 0)
    let store = try f.store()
    let cancel = Cancellation()
    let stopped = try FilesystemScanner(store: store).scan(roots: [root], cancellation: cancel) {
        if $0.detail == "Summing directory totals" { cancel.cancel() }
    }
    #expect(stopped.state == .cancelled)
    #expect(stopped.statistics?.totalsFinalized == false)
    #expect(stopped.entries == 3)
    var retained: [FileEntry] = []
    try store.walk(generation: stopped.id) { retained.append($0) }
    #expect(retained.count == 3)
    // The hard-link UPDATE ran, but cancellation rolled it back with the totals.
    #expect(retained.allSatisfy { $0.ownsObject })
    #expect(try store.sessions().first?.state == .cancelled)
    let rescan = try FilesystemScanner(store: store).scan(roots: [root])
    #expect(rescan.statistics?.totalsFinalized == true)
    #expect(rescan.statistics?.uniqueFiles == 1)
}

@Test func cancellationRetainsQueuedDirectoryObservationsAndReleasesScanLease() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    for directory in 0..<48 {
        for file in 0..<24 { try f.file("data/d\(directory)/file\(file)") }
    }
    let store = try f.store()
    let cancel = Cancellation()
    let stopped = try FilesystemScanner(store: store).scan(
        roots: [root], options: ScanOptions(workers: 12, progressInterval: 0), cancellation: cancel
    ) {
        if $0.phase == .scanning && $0.session.entries > 0 { cancel.cancel() }
    }
    #expect(stopped.state == .cancelled)
    #expect(stopped.statistics?.totalsFinalized == false)
    var all: [FileEntry] = []
    try store.walk(generation: stopped.id) { all.append($0) }
    #expect(all.count == stopped.entries)
    let ids = Set(all.map(\.id))
    #expect(all.allSatisfy { $0.parentID == nil || ids.contains($0.parentID!) })
    let lease = try store.acquireScanLease()
    flock(lease, LOCK_UN)
    close(lease)
}

@Test func folderTotalsDoNotDependOnPaginationOrFilters() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    for i in 0..<25 { try f.file("data/\(i)", "12345") }
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [root])
    let rootEntry = try #require(store.page(EntryQuery(generation: scan.id)).entries.first)
    var query = EntryQuery(generation: scan.id, parentID: rootEntry.id)
    query.limit = 3
    query.search = "1"
    #expect(try store.page(query).entries.count == 3)
    let totals = try store.totals(generation: scan.id, directoryID: rootEntry.id)
    #expect(totals.files == 25)
    #expect(totals.logical == 125)
    #expect(totals == (try store.totals(generation: scan.id)))
}

@Test func pathPresentationPreservesHomeBoundariesAndGraphemes() throws {
    let home = FilePath("/Users/fixture")
    #expect(PathPresentation.abbreviated(home, home: home) == "~")
    #expect(PathPresentation.abbreviated(home.appending("a/b"), home: home) == "~/a/b")
    #expect(PathPresentation.abbreviated(FilePath("/Users/fixture-other/a"), home: home) == "/Users/fixture-other/a")
    #expect(PathPresentation.abbreviated(home.appending("a\nb\u{1b}"), home: home) == "~/a\\nb\\u{1B}")
    let graphemes = "a\u{301}👩🏽‍💻🧑‍🧑‍🧒‍🧒🇩🇪e\u{301}"
    #expect(PathPresentation.shortened(graphemes, characters: 3) == "a\u{301}…e\u{301}")
    #expect(PathPresentation.shortened(graphemes, characters: 1) == "…")
    #expect(PathPresentation.shortened(graphemes, characters: 0).isEmpty)
    #expect(PathPresentation.shortened(graphemes, characters: 8) == graphemes)
}

@Test func legacyScanPayloadDecodesWithoutStatistics() throws {
    let session = ScanSession(roots: [FilePath("/fixture")])
    var json = try JSONSerialization.jsonObject(with: Codec.encoder().encode(session)) as! [String: Any]
    json.removeValue(forKey: "statistics")
    let decoded = try Codec.decoder().decode(ScanSession.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded.statistics == nil)
    #expect(decoded.roots == session.roots)
}

@Test func filesystemBoundarySkipsEnrichmentAndContributesNoBytesOrDuplicateCandidate() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let file = try f.file("data/file", "outside selected filesystem")
    var skipped = try Metadata.observe(file, expectedDevice: Metadata.token(file).device + 1)
    #expect(skipped.scanSkipReason == .filesystemBoundary)
    #expect(skipped.logical == nil && skipped.allocated == nil && skipped.dataFork == nil)
    #expect(skipped.volumeUUID == nil && skipped.filesystem == nil)
    let store = try f.store()
    let session = try store.begin(roots: [root])
    var parent = try Metadata.observe(root)
    parent.id = 1
    parent.generation = session.id
    skipped.id = 2
    skipped.parentID = 1
    skipped.depth = 1
    skipped.generation = session.id
    try store.insert([parent, skipped])
    try store.aggregate(generation: session.id)
    let totals = try store.totals(generation: session.id)
    #expect(totals.logical == 0 && totals.allocated == 0 && totals.files == 0)
    #expect(totals.unknown == 1)
    #expect(try store.entry(2)?.ownsObject == false)
}

@Test func cancelledReportMarksUnreconciledDirectoryTotalsAsProvisional() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file")
    let store = try f.store()
    let cancellation = Cancellation()
    let session = try FilesystemScanner(store: store).scan(roots: [root], cancellation: cancellation) {
        if $0.phase == .finalizing { cancellation.cancel() }
    }
    let builder = ReportBuilder(redact: true)
    let json = f.root.appendingPathComponent("cancelled.json")
    let stream = try ReportStream(destination: json, session: session, builder: builder, markdown: false)
    try store.walk(generation: session.id) { try stream.append(builder.item($0)) }
    try stream.finish()
    let report = try Codec.decoder().decode(Report.self, from: Data(contentsOf: json))
    #expect(report.totalsFinalized == false)
    #expect(report.scanStatistics?.files == 1)
    #expect(report.limitations.contains { $0.contains("not measured zero") })
    let markdown = f.root.appendingPathComponent("cancelled.md")
    let textStream = try ReportStream(destination: markdown, session: session, builder: builder, markdown: true)
    try store.walk(generation: session.id) { try textStream.append(builder.item($0)) }
    try textStream.finish()
    let text = try String(contentsOf: markdown, encoding: .utf8)
    #expect(text.contains("Totals finalized: false"))
    #expect(text.contains("Provisional logical bytes:"))
    #expect(!text.contains("Unique logical bytes:"))
}

@Test func portableCollectorRecordsUnavailableRootsAndRejectsTooManyRoots() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/nested/file", "content")
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(
        roots: [root, f.path("missing")], options: ScanOptions(preferNativeBulk: false))
    #expect(scan.state == .completed && scan.errors == 1 && scan.entries == 4)
    #expect(scan.configuration?.engine.hasPrefix("Portable readdir") == true)
    #expect(scan.statistics?.totalsFinalized == true && scan.statistics?.logicalBytes == 7)
    let issues = try store.collectionIssues(generation: scan.id)
    #expect(issues.map(\.path) == [f.path("missing")])
    #expect(issues.first?.filesystem == nil && issues.first?.error?.contains("No such file") == true)
    let observed = try #require(try store.entry(path: f.path("data/nested/file"), generation: scan.id))
    #expect(observed.filesystem == "apfs" && observed.measurementSource?.contains("getattrlistbulk") == true)
    // The snapshot root table holds 32 roots; more are refused before any session starts.
    let roots = try (0..<33).map { try f.directory("many/\($0)") }
    #expect(throws: DirlumeError.self) { _ = try FilesystemScanner(store: store).scan(roots: roots) }
    #expect(try store.sessions().count == 1)
}
