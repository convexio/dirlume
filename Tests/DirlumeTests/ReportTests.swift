// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Analysis
import BackupAudit
import DirlumeCore
import FilesystemIndex
import Foundation
import Reporting
import Testing

@Test func redactedReportDoesNotLeakRawPathBytesOrContext() throws {
    let f = try Fixture()
    defer { f.clean() }
    let path = try f.file("sensitive-secret-name/file", "x")
    let e = try entry(path)
    let builder = ReportBuilder(redact: true)
    let p = PolicyEvidence(.excluded, "Ancestor /private/sensitive path with spaces is excluded")
    let report = builder.report(
        session: ScanSession(roots: [path]), items: [builder.item(e, policy: p)], selectionComplete: true)
    let json = String(decoding: try Codec.encoder().encode(report), as: UTF8.self)
    #expect(!json.contains("sensitive"))
    #expect(!json.contains(path.bytes.base64EncodedString()))
    #expect(json.contains("pathRedacted"))
    #expect(!ReportBuilder.markdown(report).contains("sensitive"))
}

@Test func streamedReportIncludesEveryEntryAndIsAtomic() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    for i in 0..<12 { try f.file("data/\(i)") }
    let store = try f.store()
    let session = try FilesystemScanner(store: store).scan(roots: [data])
    let out = f.root.appendingPathComponent("report.json")
    try Data("existing report".utf8).write(to: out)
    do {
        let b = ReportBuilder(redact: true)
        let stream = try ReportStream(destination: out, session: session, builder: b, markdown: false)
        try store.walk(generation: session.id) { try stream.append(b.item($0)) }
        try stream.finish()
        #expect(stream.count == 13)
    }
    let report = try Codec.decoder().decode(Report.self, from: Data(contentsOf: out))
    #expect(report.items.count == 13)
    #expect(report.selectedEntryCount == 13)
    #expect(report.selectionComplete)
    #expect(!String(decoding: try Data(contentsOf: out), as: UTF8.self).contains(f.root.path))
}

@Test func exportSnapshotRemainsCoherentWhileWriterPublishes() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    try f.file("data/a")
    let store = try f.store()
    let scan = try FilesystemScanner(store: store).scan(roots: [data])
    try store.withReadSnapshot { snapshot in
        var before = 0
        try snapshot.walk(generation: scan.id) { _ in before += 1 }
        var extra = try entry(f.file("data/b"))
        extra.id = try store.nextID()
        extra.generation = scan.id
        extra.parentID = 1
        extra.depth = 1
        try store.insert([extra])
        var after = 0
        try snapshot.walk(generation: scan.id) { _ in after += 1 }
        #expect(before == 2)
        #expect(after == before)
    }
    var actual = 0
    try store.walk(generation: scan.id) { _ in actual += 1 }
    #expect(actual == 3)
}

@Test func sharedReportExportJoinsStoredEvidenceAcrossPages() throws {
    let f = try Fixture()
    defer { f.clean() }
    let data = try f.directory("data")
    for i in 0..<300 { try f.file("data/\(i)") }
    let store = try f.store()
    let session = try FilesystemScanner(store: store).scan(roots: [data])
    var ids: [Int64] = []
    try store.walk(generation: session.id) { ids.append($0.id) }
    // Evidence only on a later page: per-page range lookups must attach it to exactly that entry.
    let target = ids[280]
    try store.saveAnalysis(
        generation: session.id, entry: target, kind: AnalysisKind.policy, label: "excluded",
        value: PolicyEvidence(.excluded, "Time Machine excluded"))
    let export = ReportExport(classificationKind: "classification:test")
    let out = f.root.appendingPathComponent("report.json")
    #expect(try export.write(store: store, session: session, destination: out, markdown: false, redact: false) == 301)
    let report = try Codec.decoder().decode(Report.self, from: Data(contentsOf: out))
    let index = try #require(ids.firstIndex(of: target))
    #expect(report.items.enumerated().filter { $0.element.policy != nil }.map(\.offset) == [index])
    #expect(report.items[index].policy?.reason == "Time Machine excluded")
    let markdown = f.root.appendingPathComponent("report.md")
    try export.write(store: store, session: session, destination: markdown, markdown: true, redact: false)
    let text = try String(contentsOf: markdown, encoding: .utf8)
    #expect(text.contains("Current policy: excluded") && text.contains("Unique logical bytes:"))
}
