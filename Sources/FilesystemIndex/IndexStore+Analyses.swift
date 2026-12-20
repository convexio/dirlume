// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import DirlumeCore
import Foundation

extension IndexStore {
    public func saveAnalysis<T: Encodable>(generation: Int64, entry: Int64, kind: String, label: String, value: T)
        throws
    {
        try execute(
            "INSERT OR REPLACE INTO analyses VALUES(?,?,?,?,?)",
            [
                .integer(generation), .integer(entry), .text(kind), .text(label),
                .blob(try Codec.encoder().encode(value)),
            ])
    }
    public func saveAnalyses<T: Encodable>(generation: Int64, kind: String, values: [(Int64, String, T)]) throws {
        guard !values.isEmpty else { return }
        let encoded = try values.map { ($0.0, $0.1, try Codec.encoder().encode($0.2)) }
        try lock.withLock {
            try execute("BEGIN IMMEDIATE")
            do {
                let statement = try statement("INSERT OR REPLACE INTO analyses VALUES(?,?,?,?,?)", [])
                defer { sqlite3_finalize(statement) }
                for (id, label, bytes) in encoded {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    bind([.integer(generation), .integer(id), .text(kind), .text(label), .blob(bytes)], to: statement)
                    guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
                }
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }
    public func analysis<T: Decodable>(_ type: T.Type, generation: Int64, entry: Int64, kind: String) throws -> T? {
        try rows(
            "SELECT payload FROM analyses WHERE generation=? AND entry=? AND kind=?",
            [.integer(generation), .integer(entry), .text(kind)]
        ).first.map { try Codec.decoder().decode(type, from: $0[0].blob!) }
    }
    public func prepareDuplicateCandidates(generation: Int64) throws {
        try execute(
            "DELETE FROM analyses WHERE generation=? AND kind IN ('duplicateCandidate','fingerprint','fullCandidate','digest')",
            [.integer(generation)])
        // Empty data forks carry no reclaimable duplicate content.
        try execute(
            "INSERT INTO analyses(generation,entry,kind,label,payload) SELECT generation,id,'duplicateCandidate','',x'7b7d' FROM scan_entries WHERE generation=? AND kind='file' AND owner=1 AND data>0 AND data IN (SELECT data FROM scan_entries WHERE generation=? AND kind='file' AND owner=1 AND data>0 GROUP BY data HAVING COUNT(*)>1)",
            [.integer(generation), .integer(generation)])
    }
    public func prepareFullHashCandidates(generation: Int64) throws {
        try execute(
            "INSERT INTO analyses(generation,entry,kind,label,payload) SELECT generation,entry,'fullCandidate','',x'7b7d' FROM analyses WHERE generation=? AND kind='fingerprint' AND label IN (SELECT label FROM analyses WHERE generation=? AND kind='fingerprint' GROUP BY label HAVING COUNT(*)>1)",
            [.integer(generation), .integer(generation)])
    }
    public func walkCandidates(
        generation: Int64, stage: String, cancellation: Cancellation, _ body: (FileEntry) throws -> Void
    ) throws {
        guard ["duplicateCandidate", "fullCandidate"].contains(stage) else {
            throw DirlumeError.message("Invalid duplicate stage")
        }
        var after: Int64 = 0
        while true {
            try cancellation.check()
            let entries = try rows(
                "SELECT \(Self.projection) FROM analyses a JOIN scan_entries e ON a.entry=e.id AND a.generation=e.generation WHERE a.generation=? AND a.kind=? AND a.entry>? ORDER BY a.entry LIMIT 256",
                [.integer(generation), .text(stage), .integer(after)]
            ).map(decode)
            if entries.isEmpty { return }
            for e in entries {
                try cancellation.check()
                try body(e)
                after = e.id
            }
        }
    }
    public func duplicateLabels(generation: Int64, after: String = "", limit: Int = 100) throws -> (
        labels: [String], total: Int
    ) {
        let total = try rows(
            "SELECT COUNT(*) FROM (SELECT label FROM analyses WHERE generation=? AND kind='digest' GROUP BY label HAVING COUNT(*)>1)",
            [.integer(generation)]
        ).first!.first!.integer!
        let labels = try rows(
            "SELECT label FROM analyses WHERE generation=? AND kind='digest' AND label>? GROUP BY label HAVING COUNT(*)>1 ORDER BY label LIMIT ?",
            [.integer(generation), .text(after), .integer(Int64(min(limit, 200)))]
        ).compactMap { row -> String? in
            if case .text(let s) = row[0] { return s }
            return nil
        }
        return (labels, Int(total))
    }
    public func digestMembers<T: Decodable>(
        generation: Int64, label: String, as type: T.Type, after: Int64 = 0, limit: Int = 200
    ) throws -> [(FileEntry, T)] {
        try rows(
            "SELECT \(Self.projection),a.payload FROM analyses a JOIN scan_entries e ON a.entry=e.id AND a.generation=e.generation WHERE a.generation=? AND a.kind='digest' AND a.label=? AND a.entry>? ORDER BY a.entry LIMIT ?",
            [.integer(generation), .text(label), .integer(after), .integer(Int64(min(limit, 500)))]
        ).map { (try decode($0), try Codec.decoder().decode(type, from: $0[7].blob!)) }
    }
}

/// Stored analysis payloads for one entry, keyed by analysis kind.
public struct StoredAnalyses: Sendable {
    public var payloads: [String: Data] = [:]
    public func value<T: Decodable>(_ type: T.Type, kind: String) throws -> T? {
        try payloads[kind].map { try Codec.decoder().decode(type, from: $0) }
    }
}

extension IndexStore {
    /// Walks a generation in ID order and supplies each entry's stored analyses of the requested kinds.
    /// One range query per 256-entry page replaces per-entry/per-kind lookups.
    public func walkWithAnalyses(
        generation: Int64, kinds: [String], cancellation: Cancellation = Cancellation(),
        _ body: (FileEntry, StoredAnalyses) throws -> Void
    ) throws {
        guard let source = try self.source(for: generation)?.table else { return }
        let kinds = Array(Set(kinds)).sorted()
        let placeholders = Array(repeating: "?", count: kinds.count).joined(separator: ",")
        var after: Int64 = 0
        while true {
            try cancellation.check()
            let page = try rows(
                "SELECT \(Self.projection) FROM \(source) e WHERE generation=? AND id>? ORDER BY id LIMIT 256",
                [.integer(generation), .integer(after)]
            ).map(decode)
            guard let first = page.first, let last = page.last else { return }
            var stored: [Int64: StoredAnalyses] = [:]
            if !kinds.isEmpty {
                for row in try rows(
                    "SELECT entry,kind,payload FROM analyses WHERE generation=? AND entry BETWEEN ? AND ? AND kind IN (\(placeholders))",
                    [.integer(generation), .integer(first.id), .integer(last.id)] + kinds.map { .text($0) })
                {
                    guard case .text(let kind) = row[1] else { continue }
                    stored[row[0].integer!, default: StoredAnalyses()].payloads[kind] = row[2].blob!
                }
            }
            for e in page {
                try cancellation.check()
                try body(e, stored[e.id] ?? StoredAnalyses())
                after = e.id
            }
        }
    }
}
