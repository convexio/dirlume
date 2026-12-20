// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import DirlumeCore
import Foundation

public enum AggregationPhase: Sendable { case hardLinks, directoryTotals }

/// Legacy `entries` rows: observations from schema-1/2 collectors, catalog
/// annotations that override native rows, and synthetic benchmark catalogs.
/// New scans never write observations here.
extension IndexStore {
    public func insert(_ entries: [FileEntry]) throws {
        guard !entries.isEmpty else { return }
        try lock.withLock {
            try ensureLegacyIndexes()
            // Reuse one prepared statement and encoder for the entire batch.
            // Storage JSON does not need the pretty/sorted presentation format.
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let sql =
                "INSERT INTO entries(id,generation,parent,depth,path,name,display,kind,object,logical,allocated,data,count,unknown,owner,payload) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
            let s = try statement(sql, [])
            defer { sqlite3_finalize(s) }
            try execute("BEGIN IMMEDIATE")
            do {
                for e in entries {
                    sqlite3_reset(s)
                    sqlite3_clear_bindings(s)
                    bind(
                        [
                            .integer(e.id), .integer(e.generation), e.parentID.map(Value.integer) ?? .null,
                            .integer(Int64(e.depth)),
                            .blob(e.path.bytes), .blob(e.rawName), .text(e.name), .text(e.kind.rawValue),
                            e.token.map { .text($0.objectKey) } ?? .null,
                            .integer(e.kind == .file && e.scanSkipReason == nil ? e.logical ?? 0 : 0),
                            .integer(e.kind == .file && e.scanSkipReason == nil ? e.allocated ?? 0 : 0),
                            .integer(e.kind == .file && e.scanSkipReason == nil ? e.dataFork ?? 0 : 0),
                            .integer(e.kind == .file && e.scanSkipReason == nil ? 1 : 0),
                            .integer(e.error == nil ? 0 : 1),
                            .integer(e.scanSkipReason == nil ? 1 : 0),
                            .blob(try encoder.encode(e)),
                        ], to: s)
                    guard sqlite3_step(s) == SQLITE_DONE else { throw failure() }
                }
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }
    public func setError(id: Int64, _ reason: String) throws {
        guard var e = try entry(id) else { return }
        e.error = reason
        if try rows("SELECT id FROM entries WHERE id=?", [.integer(id)]).isEmpty {
            try insert([e])
            try execute(
                "UPDATE entries SET logical=?,allocated=?,data=?,count=?,unknown=?,owner=? WHERE id=?",
                [
                    .integer(e.logicalTotal), .integer(e.allocatedTotal), .integer(e.dataTotal), .integer(e.fileCount),
                    .integer(max(1, e.unknownCount)), .integer(e.ownsObject ? 1 : 0), .integer(id),
                ])
        }
        try execute(
            "UPDATE entries SET unknown=1,payload=? WHERE id=?", [.blob(try Codec.encoder().encode(e)), .integer(id)])
    }
    public func aggregate(
        generation: Int64, cancellation: Cancellation = Cancellation(),
        progress: (AggregationPhase) -> Void = { _ in }
    ) throws {
        try lock.withLock {
            try cancellation.check()
            // Cancellation interrupts a long SQL statement as well as the loop.
            // Roll back all aggregate changes together rather than leaving mixed totals.
            sqlite3_progress_handler(
                db, 1000,
                { pointer in
                    guard let pointer else { return 0 }
                    return Unmanaged<Cancellation>.fromOpaque(pointer).takeUnretainedValue().isCancelled ? 1 : 0
                }, Unmanaged.passUnretained(cancellation).toOpaque())
            defer { sqlite3_progress_handler(db, 0, nil, nil) }
            try execute("BEGIN IMMEDIATE")
            do {
                progress(.hardLinks)
                try cancellation.check()
                // Representative raw path is deterministic; hard links contribute once across selected roots.
                try execute(
                    "UPDATE entries SET owner=0,logical=0,allocated=0,data=0,count=0 WHERE generation=? AND kind='file' AND id NOT IN (SELECT id FROM entries e WHERE generation=? AND kind='file' AND path=(SELECT MIN(path) FROM entries x WHERE x.generation=e.generation AND x.object=e.object))",
                    [.integer(generation), .integer(generation)])
                let depth = try rows(
                    "SELECT COALESCE(MAX(depth),0) FROM entries WHERE generation=?", [.integer(generation)]
                )
                .first!.first!.integer!
                progress(.directoryTotals)
                for d in stride(from: depth, through: 0, by: -1) {
                    try cancellation.check()
                    // Aggregation is a worker operation. It never runs on navigation queries.
                    try execute(
                        """
                        UPDATE entries AS e SET
                        logical=COALESCE((SELECT SUM(logical) FROM entries WHERE generation=e.generation AND parent=e.id),0),
                        allocated=COALESCE((SELECT SUM(allocated) FROM entries WHERE generation=e.generation AND parent=e.id),0),
                        data=COALESCE((SELECT SUM(data) FROM entries WHERE generation=e.generation AND parent=e.id),0),
                        count=COALESCE((SELECT SUM(count) FROM entries WHERE generation=e.generation AND parent=e.id),0),
                        unknown=MAX(unknown,COALESCE((SELECT SUM(unknown) FROM entries WHERE generation=e.generation AND parent=e.id),0))
                        WHERE generation=? AND depth=? AND kind='directory'
                        """, [.integer(generation), .integer(d)])
                }
                try cancellation.check()
                try execute("COMMIT")
            } catch {
                sqlite3_progress_handler(db, 0, nil, nil)
                try? execute("ROLLBACK")
                if cancellation.isCancelled { throw CancellationError() }
                throw error
            }
        }
    }
}
