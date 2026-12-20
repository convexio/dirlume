// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Testing

@Test func compactingCatalogReclaimsDeletedLegacyPagesAndKeepsOtherGenerations() throws {
    let f = try Fixture()
    defer { f.clean() }
    let store = try f.store()
    var first = try store.begin(roots: [f.path("synthetic")])
    var second = try store.begin(roots: [f.path("retained")])
    first.state = .completed
    second.state = .completed
    try store.save(first)
    try store.save(second)
    var entries: [FileEntry] = []
    for id in 1...3000 {
        var entry = FileEntry(path: f.path("synthetic/file-\(id)"))
        entry.id = Int64(id)
        entry.generation = first.id
        entry.kind = .file
        entries.append(entry)
    }
    var retained = FileEntry(path: f.path("retained"))
    retained.id = 3001
    retained.generation = second.id
    entries.append(retained)
    try store.insert(entries)
    let before = try store.storage().catalogBytes
    try store.deleteGeneration(first.id)
    try store.compact()
    #expect(try store.storage().catalogBytes < before / 2)
    #expect(try store.entry(retained.id)?.path == retained.path)
    #expect(try store.sessions().map(\.id) == [second.id])
}

@Test func scanRetentionPinsRecoveryReferencesAndNeverReusesIdentifiers() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file", "content")
    let store = try f.store()
    var scans: [ScanSession] = []
    for _ in 0..<4 { scans.append(try FilesystemScanner(store: store).scan(roots: [root])) }
    let last = scans[3]
    let highWater = try store.nextID()
    let lastRoot = try #require(try store.page(EntryQuery(generation: last.id)).entries.first)
    try store.setPinned(generation: scans[0].id, pinned: true)
    try store.pruneGenerations(keeping: 1, preserving: [scans[1].id])
    #expect(Set(try store.sessions().map(\.id)) == Set([scans[0].id, scans[1].id, last.id]))
    #expect(throws: DirlumeError.self) { try store.deleteGeneration(scans[0].id) }
    #expect(throws: DirlumeError.self) { try store.deleteGeneration(scans[1].id, preserving: [scans[1].id]) }
    // An export's already-open WAL/native snapshot survives deletion elsewhere.
    try store.withReadSnapshot { snapshot in
        #expect(try snapshot.page(EntryQuery(generation: last.id)).entries.count == 1)
        #expect(throws: DirlumeError.self) { try snapshot.save(last) }  // Read-only connection.
        try store.deleteGeneration(last.id)
        #expect(try snapshot.page(EntryQuery(generation: last.id)).entries.first?.id == lastRoot.id)
    }
    #expect(try store.entry(lastRoot.id) == nil)
    #expect(try store.page(EntryQuery(generation: last.id)).entries.isEmpty)
    #expect(
        !FileManager.default.fileExists(atPath: store.nativeDirectory.appendingPathComponent("\(last.id).dls").path))
    let next = try FilesystemScanner(store: store).scan(roots: [root])
    #expect(next.id > last.id)
    #expect(try store.page(EntryQuery(generation: next.id)).entries.first!.id >= highWater)
    let usage = try store.storage()
    #expect(usage.snapshotBytes > 0 && usage.catalogBytes > 0)
    #expect(usage.generations.filter(\.pinned).map(\.id) == [scans[0].id])
    let lease = try store.acquireScanLease()
    defer {
        flock(lease, LOCK_UN)
        close(lease)
    }
    #expect(throws: DirlumeError.self) { try store.deleteGeneration(next.id) }
    #expect(throws: DirlumeError.self) { try store.setPinned(generation: next.id, pinned: true) }
}

@Test func committedDeletionIsFinishedOnReopenAndLegacyIDsStayMonotonic() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file")
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [root], options: ScanOptions(preferNativeBulk: false))
    let high = try store.nextID()
    try store.deleteGeneration(scan.id)
    let reopened = try IndexStore(path: store.path)
    let next = try FilesystemScanner(store: reopened).scan(roots: [root], options: ScanOptions(preferNativeBulk: false))
    #expect(next.id > scan.id)
    #expect(try reopened.page(EntryQuery(generation: next.id)).entries.first!.id >= high)
    // Simulate interruption after a catalog tombstone commits, before artifact unlink.
    let native = try FilesystemScanner(store: reopened).scan(roots: [root])
    let artifact = reopened.nativeDirectory.appendingPathComponent("\(native.id).dls")
    var database: OpaquePointer?
    #expect(sqlite3_open(reopened.path.path, &database) == SQLITE_OK)
    defer { sqlite3_close(database) }
    #expect(
        sqlite3_exec(
            database, "INSERT INTO deleted_scans VALUES(\(native.id)); DELETE FROM scans WHERE id=\(native.id)", nil,
            nil, nil) == SQLITE_OK)
    #expect(FileManager.default.fileExists(atPath: artifact.path))
    _ = try IndexStore(path: store.path)
    #expect(!FileManager.default.fileExists(atPath: artifact.path))
}

@Test func processDeathAfterNativeCheckpointRecoversOnlyValidatedProvisionalObservations() throws {
    let f = try Fixture()
    defer { f.clean() }
    let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let binary = f.root.appendingPathComponent("checkpoint-crash")
    let cSources = try FileManager.default.contentsOfDirectory(
        at: project.appendingPathComponent("Sources/NativeIndex"),
        includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "c" }.map(\.path).sorted()
    let compiler = try ProcessRunner.run(
        executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
        arguments: [
            "clang", "-O1", "-g", "-fsanitize=address,undefined", "-fno-omit-frame-pointer",
            "-I", project.appendingPathComponent("Sources/NativeIndex/include").path,
            "-I", project.appendingPathComponent("Sources/NativeIndex").path,
            project.appendingPathComponent("Tests/NativeIndexSafety/checkpoint-crash.c").path,
        ]
            + cSources + ["-lsqlite3", "-o", binary.path], timeout: 30)
    try #require(compiler.complete)
    let root = f.path("crash-data")
    let store = try f.store()
    let session = try store.begin(roots: [root])
    try FileManager.default.createDirectory(at: store.nativeDirectory, withIntermediateDirectories: true)
    let destination = store.nativeDirectory.appendingPathComponent("\(session.id).dls")
    let killed = try ProcessRunner.run(
        executable: binary, arguments: [root.display, destination.path],
        environment: ["ASAN_OPTIONS": "detect_leaks=0", "UBSAN_OPTIONS": "halt_on_error=1"], timeout: 30)
    #expect(killed.exitCode == 77)
    #expect(killed.stderr.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
    // Reusing a store opened before the other process died must recover first,
    // so the next scan cannot allocate identifiers already present in its checkpoint.
    let subsequent = try FilesystemScanner(store: store).scan(roots: [root])
    let recovered = try IndexStore(path: store.path)
    let interrupted = try #require(try recovered.sessions().first(where: { $0.id == session.id }))
    #expect(try recovered.page(EntryQuery(generation: subsequent.id)).entries.first!.id > interrupted.entries)
    #expect(interrupted.state == .interrupted)
    #expect(interrupted.entries >= 1 && interrupted.entries <= 20002)
    #expect(interrupted.statistics?.totalsFinalized == false)
    #expect(interrupted.recoveryNote?.contains("Recovered") == true)
    let query = EntryQuery(generation: session.id)
    // A first checkpoint may contain only the selected root. Full nontrivial
    // observation/index recovery is covered by checkpoint-format.c.
    #expect(try recovered.page(query).entries.count > 0)
    #expect(FileManager.default.fileExists(atPath: destination.path))
    // Truncated checkpoints never become queryable artifacts.
    let failed = try recovered.begin(roots: [root])
    let corrupt = recovered.nativeDirectory.appendingPathComponent("\(failed.id).dls.checkpoint")
    try Data("truncated".utf8).write(to: corrupt)
    let reopened = try IndexStore(path: store.path)
    #expect(try reopened.sessions().first?.recoveryNote?.contains("failed validation") == true)
    #expect(try reopened.page(EntryQuery(generation: failed.id)).entries.isEmpty)
    // A rejected artifact is set aside: later launches neither revalidate nor recount it.
    #expect(FileManager.default.fileExists(atPath: corrupt.path + ".rejected"))
    let errors = try reopened.sessions().first?.errors
    #expect(try IndexStore(path: store.path).sessions().first?.errors == errors)
}

@Test func committedJournalFramesRecoverAcrossSpillAndReserveEveryIdentifier() throws {
    let f = try Fixture()
    defer { f.clean() }
    let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let binary = f.root.appendingPathComponent("journal-crash")
    let sources = try FileManager.default.contentsOfDirectory(
        at: project.appendingPathComponent("Sources/NativeIndex"), includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "c" }.map(\.path).sorted()
    let compile = try ProcessRunner.run(
        executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
        arguments: [
            "clang", "-O1", "-g", "-fsanitize=address,undefined", "-fno-omit-frame-pointer",
            "-I", project.appendingPathComponent("Sources/NativeIndex/include").path,
            "-I", project.appendingPathComponent("Sources/NativeIndex").path,
            project.appendingPathComponent("Tests/NativeIndexSafety/journal.c").path,
        ] + sources + ["-lsqlite3", "-o", binary.path], timeout: 30)
    try #require(compile.complete)
    let root = try f.directory("data")
    let store = try f.store()
    let scan = try store.begin(roots: [root])
    #expect(scan.id == 1)
    try FileManager.default.createDirectory(at: store.nativeDirectory, withIntermediateDirectories: true)
    let crash = try ProcessRunner.run(
        executable: binary, arguments: [store.nativeDirectory.path, "--crash-large"],
        environment: ["ASAN_OPTIONS": "detect_leaks=0", "UBSAN_OPTIONS": "halt_on_error=1"], timeout: 30)
    #expect(crash.exitCode == 77 && crash.stderr.isEmpty)
    let recovered = try IndexStore(path: store.path)
    let interrupted = try #require(try recovered.sessions().first)
    #expect(interrupted.state == .interrupted && interrupted.entries == 700000)
    #expect(interrupted.errors == 1 && interrupted.statistics?.totalsFinalized == false)
    #expect(try recovered.nextID() == 700001)
    let last = try #require(try recovered.entry(700000))
    #expect(last.generation == scan.id && last.kind == .file)
    #expect(try recovered.entry(1)?.error != nil)
    let next = try FilesystemScanner(store: recovered).scan(roots: [root])
    #expect(try recovered.page(EntryQuery(generation: next.id)).entries.first?.id == 700001)
    #expect(next.state == .completed)
}
