// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import DuplicateAnalysis
import FilesystemIndex
import Foundation
import Testing

@Test func contentDefinitionIncludesForksAndSeparatesMetadata() throws {
    let f = try Fixture()
    defer { f.clean() }
    let a = try f.file("a", "same")
    let b = try f.file("b", "same")
    let first = try ContentHasher.hash(a)
    let equal = try ContentHasher.hash(b)
    #expect(first.digest == equal.digest)
    try fork(a, "fork")
    #expect(try ContentHasher.hash(a).digest != equal.digest)
    try fork(b, "fork")
    #expect(try ContentHasher.hash(a).digest == ContentHasher.hash(b).digest)
    let tag = Data("tag".utf8)
    _ = tag.withUnsafeBytes { bytes in
        b.withCString { setxattr($0, "user.dirlume", bytes.baseAddress, tag.count, 0, 0) }
    }
    let changed = try ContentHasher.hash(b)
    #expect(try ContentHasher.hash(a).digest == changed.digest)
    #expect(try ContentHasher.hash(a).metadataDigest != changed.metadataDigest)
    let cancel = Cancellation()
    cancel.cancel()
    #expect(throws: CancellationError.self) { _ = try ContentHasher.hash(a, cancellation: cancel) }
}

@Test func duplicateStagesRejectEqualSizeDifferentContentAndHardlinks() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    let a = try f.file("data/a", "same")
    try f.file("data/b", "same")
    try f.file("data/c", "diff")
    try f.file("data/empty1", "")
    try f.file("data/empty2", "")
    let alias = f.path("data/alias")
    #expect(a.withCString { src in alias.withCString { link(src, $0) } } == 0)
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [data])
    let result = try IndexedDuplicateAnalyzer.analyze(store: store, generation: scan.id)
    #expect(result.complete)
    #expect(result.groups.count == 1)
    let group = try #require(result.groups.first)
    #expect(group.members.count == 2)
    // Empty files are never duplicate candidates.
    #expect(group.members.allSatisfy { $0.entry.dataFork == 4 })
    var candidates: [String] = []
    try store.walkCandidates(generation: scan.id, stage: "duplicateCandidate", cancellation: Cancellation()) {
        candidates.append($0.path.name)
    }
    #expect(candidates.count == 3 && !candidates.contains { $0.hasPrefix("empty") })
}

@Test func indexedDuplicatesPersistFullEvidenceAndResetStaleResults() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    try f.file("data/a", "same")
    try f.file("data/b", "same")
    try f.file("data/c", "diff")
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [data])
    let result = try IndexedDuplicateAnalyzer.analyze(store: store, generation: scan.id)
    #expect(result.complete)
    #expect(result.totalGroups == 1)
    #expect(result.groups.first?.members.count == 2)
    try f.file("data/b", "changed")
    let next = try IndexedDuplicateAnalyzer.analyze(store: store, generation: scan.id)
    #expect(!next.complete)
    #expect(next.totalGroups == 0)
}
