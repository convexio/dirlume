// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Testing

@Test func nativeBulkMatchesConservativeObserverForForksTokensAndAliases() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/.hidden", "hidden")
    try f.file("data/👩🏽‍💻-e\u{301}.txt", "unicode")
    try f.file("data/new\nline", "name")
    let a = try f.file("data/App.bundle/Contents/forked", "data fork")
    try fork(a, "resource fork")
    _ = try f.directory("data/links")
    #expect(a.withCString { source in f.path("data/links/alias").withCString { link(source, $0) } } == 0)
    #expect(root.withCString { source in f.path("data/symlink").withCString { symlink(source, $0) } } == 0)
    for i in 0..<80 { try f.file("data/tree/d\(i % 7)/file\(i).dat", String(repeating: "x", count: i * 31)) }
    var results: [[FilePath: FileEntry]] = []
    var totals: [ScanStatistics] = []
    for native in [false, true] {
        let store = try IndexStore(path: f.root.appendingPathComponent(native ? "native.sqlite" : "legacy.sqlite"))
        let session = try FilesystemScanner(store: store).scan(
            roots: [root], options: ScanOptions(workers: 12, preferNativeBulk: native))
        #expect(session.errors == 0)
        #expect(session.state == .completed)
        #expect(session.configuration?.engine.hasPrefix(native ? "APFS native bulk" : "Portable readdir") == true)
        var entries: [FilePath: FileEntry] = [:]
        try store.walk(generation: session.id) { entries[$0.path] = $0 }
        results.append(entries)
        totals.append(try #require(session.statistics))
    }
    #expect(totals[0] == totals[1])
    #expect(Set(results[0].keys) == Set(results[1].keys))
    for (path, before) in results[0] {
        let after = try #require(results[1][path])
        #expect(before.token == after.token)
        #expect(before.kind == after.kind)
        #expect(before.logical == after.logical)
        #expect(before.allocated == after.allocated)
        #expect(before.dataFork == after.dataFork)
        #expect(before.dataAllocated == after.dataAllocated)
        #expect(before.logicalTotal == after.logicalTotal)
        #expect(before.allocatedTotal == after.allocatedTotal)
        #expect(before.dataTotal == after.dataTotal)
        #expect(before.ownsObject == after.ownsObject)
        #expect(before.fileCount == after.fileCount)
        #expect(after.metadataDetailsComplete == false)
    }
}

@Test func nativePagingFiltersAndSortsAgreeWithSQLiteAcrossDifferentMeasures() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    for i in 0..<92 {
        let file = try f.file(
            "data/\(i % 9 == 0 ? ".hidden" : "file")-\(i).\(i % 3 == 0 ? "txt" : "dat")",
            String(repeating: "x", count: (i * 7919) % 16000))
        if i % 7 == 0 { try fork(file, String(repeating: "r", count: (i % 5 + 1) * 9000)) }
    }
    for i in 0..<15 { try f.file("data/nested/\(i).txt", String(repeating: "y", count: i * 499)) }
    var stores: [IndexStore] = []
    var sessions: [ScanSession] = []
    for native in [false, true] {
        let store = try IndexStore(path: f.root.appendingPathComponent(native ? "native.sqlite" : "legacy.sqlite"))
        sessions.append(
            try FilesystemScanner(store: store).scan(roots: [root], options: ScanOptions(preferNativeBulk: native)))
        stores.append(store)
    }
    for largest in [false, true] {
        for order in EntryOrder.allCases {
            for filter in 0..<4 {
                var paths: [[FilePath]] = []
                for (store, session) in zip(stores, sessions) {
                    let parent = try #require(try store.entry(path: root, generation: session.id))
                    var query = EntryQuery(generation: session.id, parentID: parent.id)
                    query.largest = largest
                    query.scope = largest ? root : nil
                    query.order = order
                    query.limit = 7
                    query.showHidden = filter == 0
                    if filter == 1 { query.fileExtension = "txt" }
                    if filter == 2 { query.minimumBytes = 8000 }
                    if filter == 3 {
                        query.search = "file-1"
                        query.filesystem = "apfs"
                    }
                    var found: [FilePath] = []
                    repeat {
                        let page = try store.page(query)
                        found += page.entries.map(\.path)
                        query.cursor = page.next
                    } while query.cursor != nil
                    #expect(Set(found).count == found.count)
                    paths.append(found)
                }
                #expect(paths[0] == paths[1])
            }
        }
    }
}

@Test func nativeGenerationsReopenWithDisjointIDsAndSupportOverrides() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let file = try f.file("data/a", "content")
    let database = f.root.appendingPathComponent("index.sqlite")
    let store = try IndexStore(path: database)
    var ids = Set<Int64>()
    for _ in 0..<6 {
        let scan = try FilesystemScanner(store: store).scan(roots: [root])
        try store.walk(generation: scan.id) { entry in
            let found = try store.entry(entry.id)
            #expect(ids.insert(entry.id).inserted)
            #expect(found?.path == entry.path)
        }
        let entry = try #require(try store.entry(path: file, generation: scan.id))
        try store.setError(id: entry.id, "fixture annotation")
        let overridden = try #require(try store.entry(entry.id))
        #expect(overridden.error == "fixture annotation")
        #expect(overridden.logicalTotal == entry.logicalTotal)
        let reopened = try IndexStore(path: database)
        #expect(try reopened.entry(entry.id)?.error == "fixture annotation")
        #expect(try reopened.nextID() > ids.max()!)
    }
}

@Test func nativeSnapshotCorruptionIsRefusedBeforeItCanBecomeEvidence() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file", "content")
    let database = f.root.appendingPathComponent("index.sqlite")
    let store = try IndexStore(path: database)
    let scan = try FilesystemScanner(store: store).scan(roots: [root])
    let artifact = store.nativeDirectory.appendingPathComponent("\(scan.id).dls")
    var bytes = try Data(contentsOf: artifact)
    bytes[bytes.count - 1] ^= 0x80
    try bytes.write(to: artifact)
    #expect(throws: DirlumeError.self) { _ = try store.page(EntryQuery(generation: scan.id)) }
    // A truncated catalog cannot reset the identifier allocator to zero.
    try Data("bad snapshot".utf8).write(to: artifact)
    #expect(throws: DirlumeError.self) { _ = try store.nextID() }
}

@Test func schemaOneObservationsMigrateWithoutChangingHistoricalRows() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/a", "historical")
    let database = f.root.appendingPathComponent("index.sqlite")
    var original: ScanSession!
    var before: [FilePath: Int64] = [:]
    do {
        // Schema-1/2 collectors stored observations as legacy rows.
        let old = try IndexStore(path: database)
        original = try old.begin(roots: [root])
        var directory = try Metadata.observe(root)
        directory.id = 1
        directory.generation = original.id
        var file = try Metadata.observe(f.path("data/a"), depth: 1)
        file.id = 2
        file.parentID = 1
        file.generation = original.id
        try old.insert([directory, file])
        try old.aggregate(generation: original.id)
        original.state = .completed
        try old.save(original)
        try old.walk(generation: original.id) { before[$0.path] = $0.logicalTotal }
        #expect(before[root] == 10 && before.count == 2)
    }
    var connection: OpaquePointer?
    #expect(sqlite3_open(database.path, &connection) == SQLITE_OK)
    #expect(sqlite3_exec(connection, "DROP VIEW scan_entries; PRAGMA user_version=1", nil, nil, nil) == SQLITE_OK)
    sqlite3_close(connection)
    let migrated = try IndexStore(path: database)
    var after: [FilePath: Int64] = [:]
    try migrated.walk(generation: original.id) { after[$0.path] = $0.logicalTotal }
    #expect(before == after)
    let next = try FilesystemScanner(store: migrated).scan(roots: [root])
    #expect(next.id == original.id + 1)
    #expect(next.configuration?.engine.contains("native bulk") == true)
    #expect(try migrated.sessions().contains { $0.id == original.id && $0.state == .completed })
}

@Test func shortDirectoryNamesFitTheLargestBulkBatchWithoutLosingEntries() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    for i in 0..<3000 { _ = try f.directory("data/d\(i)") }
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [root], options: ScanOptions(workers: 12))
    #expect(scan.configuration?.metadataReaders == 4)
    #expect(scan.entries == 3001)
    #expect(scan.errors == 0)
    #expect(scan.statistics?.directories == 3001)
    var count = 0
    try store.walk(generation: scan.id) { _ in count += 1 }
    #expect(count == 3001)
}
