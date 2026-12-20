// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Testing

@Test func rawNamesAndContainment() {
    let a = FilePath(bytes: Data("/a/é".utf8))
    let b = FilePath(bytes: Data("/a/e\u{301}".utf8))
    #expect(a != b)
    #expect(FilePath("/a").contains(a))
    #expect(!FilePath("/a").contains(FilePath("/ab")))
    #expect(normalizedRoots([FilePath("/a"), FilePath("/a/b"), FilePath("/ab")]).count == 2)
}

@Test func scannerTotalsForksLinksAndOverlaps() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    let a = try f.file("data/a", "12345")
    try fork(a, "resource")
    let alias = f.path("data/nested/alias")
    _ = try f.directory("data/nested")
    #expect(a.withCString { src in alias.withCString { link(src, $0) } } == 0)
    let other = try f.file("data/other", "abc")
    _ = try f.file("outside/ignored", "ignore")
    let sym = f.path("data/external")
    #expect(f.path("outside").withCString { src in sym.withCString { symlink(src, $0) } } == 0)
    let store = try f.store()
    let session = try FilesystemScanner(store: store).scan(roots: [data, f.path("data/nested")])
    #expect(session.state == .completed)
    #expect(session.errors == 0)
    let root = try #require(store.page(EntryQuery(generation: session.id)).entries.first)
    #expect(root.fileCount == 2)
    #expect(root.logicalTotal == (try entry(a).logical ?? 0) + (try entry(other).logical ?? 0))
    #expect(root.dataTotal == 8)
    var all: [FileEntry] = []
    try store.walk(generation: session.id) { all.append($0) }
    #expect(all.filter { $0.token?.inode == (try? Metadata.token(a).inode) && $0.kind == .file }.count == 2)
    #expect(all.filter { !$0.ownsObject }.count == 1)
    #expect(!all.contains { $0.path.name == "ignored" })
    #expect(try Metadata.observe(a).logical == 13)
}

@Test func unknownMeasuresAndUnreadableRoots() throws {
    let f = try Fixture()
    defer { f.clean() }
    let store = try f.store()
    let session = try FilesystemScanner(store: store).scan(roots: [f.path("missing")])
    let root = try #require(store.page(EntryQuery(generation: session.id)).entries.first)
    #expect(session.errors == 1)
    #expect(root.unknownCount == 1)
    #expect(root.logical == nil)
}

@Test func cancellationAndInterruptedGeneration() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    let store = try f.store()
    let cancel = Cancellation()
    cancel.cancel()
    let stopped = try FilesystemScanner(store: store).scan(roots: [data], cancellation: cancel)
    #expect(stopped.state == .cancelled)
    _ = try store.begin(roots: [data])
    let reopened = try IndexStore(path: f.root.appendingPathComponent("state/index.sqlite"))
    #expect(try reopened.sessions().first?.state == .interrupted)
}

@Test func stableKeysetPaginationAndFilterBinding() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    for i in 0..<20 { try f.file("data/\(i)", String(repeating: "a", count: i / 3 + 1)) }
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [data])
    var q = EntryQuery(generation: scan.id)
    q.largest = true
    q.limit = 3
    var ids: [Int64] = []
    repeat {
        let p = try store.page(q)
        ids += p.entries.map(\.id)
        q.cursor = p.next
    } while q.cursor != nil
    #expect(ids.count == 20)
    #expect(Set(ids).count == 20)
    var changed = q
    q.cursor = try store.page(q).next
    changed.cursor = q.cursor
    changed.search = "changed"
    #expect(throws: DirlumeError.self) { _ = try store.page(changed) }
}

@Test func activeScanLeaseDoesNotBecomeInterruptedOnSecondConnection() throws {
    let f = try Fixture()
    defer { f.clean() }
    let store = try f.store()
    let lease = try store.acquireScanLease()
    defer {
        flock(lease, LOCK_UN)
        close(lease)
    }
    _ = try store.begin(roots: [f.path("data")])
    let reader = try IndexStore(path: f.root.appendingPathComponent("state/index.sqlite"))
    #expect(try reader.sessions().first?.state == .running)
    #expect(throws: DirlumeError.self) { _ = try reader.acquireScanLease() }
}

@Test func rawStringPathsDoNotNormalizeUnicode() {
    let nfc = "/data/é"
    let nfd = "/data/e\u{301}"
    #expect(FilePath(nfc).bytes == Data(nfc.utf8))
    #expect(FilePath(nfc) != FilePath(nfd))
    #expect(FilePath("/data/a/../b") == FilePath("/data/b"))
}
