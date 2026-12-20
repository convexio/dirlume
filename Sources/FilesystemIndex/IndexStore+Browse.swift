// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import Darwin
import DirlumeCore
import Foundation
import NativeIndex

public enum EntryOrder: String, CaseIterable, Hashable, Sendable { case logical, allocated, dataFork, name }
public struct EntryQuery: Sendable {
    public var generation: Int64
    public var parentID: Int64?
    public var scope: FilePath?
    public var largest = false
    public var search = ""
    public var showHidden = true
    public var minimumBytes: Int64 = 0
    public var fileExtension = ""
    public var filesystem = ""
    public var classification = ""
    public var classificationKind = "classification"
    public var policy = ""
    public var policyKind = "policy"
    public var order: EntryOrder = .logical
    public var reversed = false
    public var cursor: EntryCursor?
    public var limit = 200
    public init(generation: Int64, parentID: Int64? = nil) {
        self.generation = generation
        self.parentID = parentID
    }
}
public struct EntryCursor: Sendable {
    public let generation: Int64, id: Int64, value: Int64
    public let queryKey: String
    public let name: Data
}
public struct EntryPage: Sendable {
    public let entries: [FileEntry]
    public let next: EntryCursor?
}
public struct DirectoryTotals: Sendable, Equatable {
    public var logical: Int64, allocated: Int64, data: Int64, files: Int64, unknown: Int64
}

extension IndexStore {
    /// Independent of page size and explorer filters. Root totals sum the
    /// normalized selected roots; a folder lookup uses its materialized totals.
    public func totals(generation: Int64, directoryID: Int64? = nil) throws -> DirectoryTotals {
        let condition = directoryID == nil ? "parent IS NULL" : "id=?"
        var args: [Value] = [.integer(generation)]
        if let directoryID { args.append(.integer(directoryID)) }
        let row = try rows(
            "SELECT COALESCE(SUM(logical),0),COALESCE(SUM(allocated),0),COALESCE(SUM(data),0),COALESCE(SUM(count),0),COALESCE(SUM(unknown),0) FROM scan_entries WHERE generation=? AND \(condition)",
            args
        ).first!
        return DirectoryTotals(
            logical: row[0].integer!, allocated: row[1].integer!, data: row[2].integer!, files: row[3].integer!,
            unknown: row[4].integer!)
    }
    static let projection = "e.payload,e.logical,e.allocated,e.data,e.count,e.unknown,e.owner"
    func decode(_ row: [Value]) throws -> FileEntry {
        var e = try NativeScan.decode(row[0].blob!) ?? Codec.decoder().decode(FileEntry.self, from: row[0].blob!)
        e.logicalTotal = row[1].integer!
        e.allocatedTotal = row[2].integer!
        e.dataTotal = row[3].integer!
        e.fileCount = row[4].integer!
        e.unknownCount = row[5].integer!
        e.ownsObject = row[6].integer == 1
        return e
    }
    public func entry(_ id: Int64) throws -> FileEntry? {
        try rows("SELECT \(Self.projection) FROM scan_entries e WHERE id=?", [.integer(id)]).first.map(decode)
    }
    public func entry(path: FilePath, generation: Int64) throws -> FileEntry? {
        try rows(
            "SELECT \(Self.projection) FROM scan_entries e WHERE generation=? AND path=?",
            [.integer(generation), .blob(path.bytes)]
        ).first.map(decode)
    }
    /// Where a generation's rows live. A UNION view forces SQLite to repeatedly
    /// construct native payloads and probe the legacy table, so a snapshot without
    /// legacy rows (overrides) is read directly. Nil for deleted generations.
    func source(for generation: Int64) throws -> (table: String, native: Bool)? {
        guard try rows("SELECT generation FROM deleted_scans WHERE generation=?", [.integer(generation)]).isEmpty
        else { return nil }
        let native =
            try FileManager.default.fileExists(atPath: nativeDirectory.appendingPathComponent("\(generation).dls").path)
            && rows("SELECT id FROM entries WHERE generation=? LIMIT 1", [.integer(generation)]).isEmpty
        return native ? ("dirlume_native", true) : ("scan_entries", false)
    }
    public func page(_ q: EntryQuery) throws -> EntryPage {
        guard let (source, native) = try self.source(for: q.generation) else {
            return EntryPage(entries: [], next: nil)
        }
        var clauses = ["e.generation=?"]
        var args: [Value] = [.integer(q.generation)]
        if q.largest {
            clauses.append("e.kind='file'")
        } else if let parent = q.parentID {
            clauses.append("e.parent=?")
            args.append(.integer(parent))
        } else {
            clauses.append("e.parent IS NULL")
        }
        if let scope = q.scope {
            clauses.append("(e.path=? OR (e.path>=? AND e.path<?))")
            args += [.blob(scope.bytes), .blob(scope.bytes + Data([47])), .blob(scope.bytes + Data([48]))]
        }
        if !q.search.isEmpty {
            clauses.append("instr(lower(e.display),lower(?))>0")
            args.append(.text(q.search))
        }
        if !q.showHidden { clauses.append("substr(e.name,1,1)<>x'2e'") }
        let column =
            switch q.order {
            case .logical: "logical"
            case .allocated: "allocated"
            case .dataFork: "data"
            case .name: "name"
            }
        clauses.append("e.logical>=?")
        args.append(.integer(q.minimumBytes))
        for (kind, label) in [(q.classificationKind, q.classification), (q.policyKind, q.policy)] where !label.isEmpty {
            clauses.append(
                "EXISTS(SELECT 1 FROM analyses a WHERE a.generation=e.generation AND a.entry=e.id AND a.kind=? AND a.label=?)"
            )
            args += [.text(kind), .text(label)]
        }
        // Bind cursor to the complete filter/order/scope definition.
        let key =
            "\(q.generation)|\(q.parentID ?? 0)|\(q.scope?.bytes.base64EncodedString() ?? "")|\(q.largest)|\(q.search)|\(q.showHidden)|\(q.minimumBytes)|\(q.order)|\(q.reversed)|\(q.classificationKind)|\(q.classification)|\(q.policy)|\(q.policyKind)|\(q.fileExtension)|\(q.filesystem)"
        if let c = q.cursor {
            guard c.generation == q.generation, c.queryKey == key else {
                throw DirlumeError.message("Cursor belongs to a different query")
            }
            if native && !q.reversed && (q.order != .name || !q.largest) {
                clauses.append("e.after_value=? AND e.after_id=? AND e.after_name=?")
                args += [.integer(c.value), .integer(c.id), .blob(c.name)]
            }
            if q.order == .name {
                clauses.append("(e.name\(q.reversed ? "<" : ">")? OR (e.name=? AND e.id>?))")
                args += [.blob(c.name), .blob(c.name), .integer(c.id)]
            } else {
                clauses.append("(e.\(column)\(q.reversed ? ">" : "<")? OR (e.\(column)=? AND e.id>?))")
                args += [.integer(c.value), .integer(c.value), .integer(c.id)]
            }
        }
        // Indexed generated projections, never interpolate user input into SQL.
        if !q.fileExtension.isEmpty {
            clauses.append("lower(e.display) LIKE ? ESCAPE '\\'")
            args.append(
                .text(
                    "%."
                        + q.fileExtension.lowercased().replacingOccurrences(of: "\\", with: "\\\\")
                        .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")))
        }
        if !q.filesystem.isEmpty {
            clauses.append("e.filesystem=?")
            args.append(.text(q.filesystem))
        }
        let limit = min(max(q.limit, 1), 500)
        args.append(.integer(Int64(limit + 1)))
        var entries = try rows(
            "SELECT \(Self.projection) FROM \(source) e WHERE \(clauses.joined(separator: " AND ")) ORDER BY e.\(column) \((q.order == .name) != q.reversed ? "ASC" : "DESC"),e.id ASC LIMIT ?",
            args
        ).map(decode)
        let more = entries.count > limit
        if more { entries.removeLast() }
        let cursor =
            more
            ? entries.last.map {
                EntryCursor(
                    generation: q.generation, id: $0.id,
                    value: $0.bytes(q.order == .allocated ? .allocated : q.order == .dataFork ? .dataFork : .logical),
                    queryKey: key, name: $0.rawName)
            } : nil
        return EntryPage(entries: entries, next: cursor)
    }
    /// Bounded issue detail; ancestor aggregate unknown counts are not individual errors.
    public func collectionIssues(generation: Int64, limit: Int = 200) throws -> [FileEntry] {
        guard let (source, native) = try self.source(for: generation) else { return [] }
        let predicate = native ? "e.issue=1" : "e.unknown>0"
        let limit = max(1, min(1000, limit))
        var result: [FileEntry] = []
        var after: Int64 = 0
        while result.count < limit {
            let page = try rows(
                "SELECT \(Self.projection) FROM \(source) e WHERE generation=? AND id>? AND \(predicate) ORDER BY id LIMIT 256",
                [.integer(generation), .integer(after)]
            ).map(decode)
            guard !page.isEmpty else { break }
            for entry in page {
                after = entry.id
                if entry.error != nil && entry.scanSkipReason != .filesystemBoundary { result.append(entry) }
                if result.count == limit { break }
            }
        }
        return result
    }
    public func walk(
        generation: Int64, kind: EntryKind? = nil, cancellation: Cancellation = Cancellation(),
        includingPaths: ((FilePath) -> Bool)? = nil, skipped: ((Int64) throws -> Void)? = nil,
        _ body: (FileEntry) throws -> Void
    ) throws {
        guard let source = try self.source(for: generation)?.table else { return }
        var after: Int64 = 0
        while true {
            try cancellation.check()
            var args: [Value] = [.integer(generation), .integer(after)]
            if let kind { args.append(.text(kind.rawValue)) }
            if let includingPaths {
                let paths = try rows(
                    "SELECT e.id,e.path FROM \(source) e WHERE generation=? AND id>? \(kind == nil ? "" : "AND kind=?") ORDER BY id LIMIT 256",
                    args)
                guard !paths.isEmpty else { return }
                var ids: [Int64] = []
                for row in paths {
                    try cancellation.check()
                    if includingPaths(FilePath(bytes: row[1].blob!)) { ids.append(row[0].integer!) }
                }
                var entries: [Int64: FileEntry] = [:]
                if !ids.isEmpty {
                    let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
                    for entry in try rows(
                        "SELECT \(Self.projection) FROM \(source) e WHERE generation=? AND id IN (\(placeholders)) ORDER BY id",
                        [.integer(generation)] + ids.map { .integer($0) }
                    ).map(decode) { entries[entry.id] = entry }
                }
                for row in paths {
                    try cancellation.check()
                    let id = row[0].integer!
                    if let entry = entries[id] { try body(entry) } else { try skipped?(id) }
                    after = id
                }
                continue
            }
            let page = try rows(
                "SELECT \(Self.projection) FROM \(source) e WHERE generation=? AND id>? \(kind == nil ? "" : "AND kind=?") ORDER BY id LIMIT 256",
                args
            ).map(decode)
            guard !page.isEmpty else { return }
            for e in page {
                try cancellation.check()
                try body(e)
                after = e.id
            }
        }
    }
}
