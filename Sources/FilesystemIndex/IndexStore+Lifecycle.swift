// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import Darwin
import DirlumeCore
import Foundation
import NativeIndex

extension IndexStore {
    /// Every per-generation artifact name. Rejected checkpoints are kept for
    /// inspection until the generation is deleted, but never retried.
    static let artifactSuffixes = [
        ".dls", ".dls.checkpoint", ".dls.checkpoint-next", ".dls.checkpoint.rejected",
        ".dls.checkpoint-next.rejected",
    ]
    // Caller holds the scan lease, including when reusing an already-open store
    // after another process dies. Recover before allocating any new entry IDs.
    func recoverInterruptedScans(cleanArtifacts: Bool = false) throws {
        if cleanArtifacts { try finishDeletions() }
        let unfinished = try rows(
            "SELECT payload FROM scans WHERE json_extract(CAST(payload AS TEXT),'$.state') IN ('running','failed','interrupted')"
        ).map {
            try Codec.decoder().decode(ScanSession.self, from: $0[0].blob!)
        }
        for var scan in unfinished {
            let destination = nativeDirectory.appendingPathComponent("\(scan.id).dls").path
            let checkpoints = [".checkpoint", ".checkpoint-next"].map { destination + $0 }
            // Settled sessions are revisited only while a recovery artifact remains.
            if scan.state != .running
                && (FileManager.default.fileExists(atPath: destination)
                    || !checkpoints.contains { FileManager.default.fileExists(atPath: $0) })
            {
                continue
            }
            var changed = scan.state == .running
            var stats = DLStats()
            let result = dl_recover_checkpoint(destination, scan.id, &stats)
            switch result {
            case 0:
                scan.entries = Int64(stats.entries)
                scan.errors = Int64(stats.errors)
                scan.statistics = NativeScan.statistics(stats)
                scan.recoveryNote = "Recovered durable scan observations; rescan to refresh the interrupted scope"
                changed = true
            case ENOENT:
                if scan.state == .running && scan.configuration != nil {
                    scan.recoveryNote = "No durable checkpoint was available; rescan this interrupted scope"
                }
            case EINVAL:
                // Validation failure is final: set the artifacts aside so later
                // launches neither revalidate them nor count the failure again.
                for checkpoint in checkpoints { _ = rename(checkpoint, checkpoint + ".rejected") }
                // Earlier releases already counted it when the session left `.running`.
                if scan.state == .running { scan.errors += 1 }
                scan.recoveryNote = "Scan recovery artifact failed validation; no observations were promoted"
                changed = true
            default:
                // Possibly transient (I/O, memory, permissions): retried at next launch.
                if changed {
                    scan.recoveryNote =
                        "Scan recovery could not read its checkpoint (\(String(cString: strerror(result)))); recovery is retried at next launch"
                }
            }
            if scan.state == .running { scan.state = .interrupted }
            if changed { try save(scan) }
        }
    }
    public func acquireScanLease() throws -> Int32 {
        let lease = path.deletingLastPathComponent().appendingPathComponent("scan.lock")
        let fd = lease.path.withCString { open($0, O_RDWR | O_CREAT | O_NOFOLLOW_ANY, 0o600) }
        guard fd >= 0 else { throw Metadata.posix("Open scan lease") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw DirlumeError.message("Another process is scanning this index")
        }
        return fd
    }
    public func begin(roots: [FilePath], configuration: ScanConfiguration? = nil) throws -> ScanSession {
        try lock.withLock {
            try execute("BEGIN IMMEDIATE")
            do {
                let statement = try statement(
                    "SELECT MAX(COALESCE((SELECT MAX(id) FROM scans),0),COALESCE((SELECT value FROM index_metadata WHERE key='generation'),0))+1",
                    [])
                defer { sqlite3_finalize(statement) }
                guard sqlite3_step(statement) == SQLITE_ROW else { throw failure() }
                let id = sqlite3_column_int64(statement, 0)
                guard id > 0 else { throw DirlumeError.message("Scan identifier space exhausted") }
                var scan = ScanSession(id: id, roots: roots)
                scan.configuration = configuration
                try save(scan)
                try execute("INSERT OR REPLACE INTO index_metadata VALUES('generation',?)", [.integer(id)])
                try execute("COMMIT")
                return scan
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }
    public func save(_ scan: ScanSession) throws {
        try execute(
            "INSERT OR REPLACE INTO scans VALUES(?,?)", [.integer(scan.id), .blob(try Codec.encoder().encode(scan))])
    }
    public func sessions(limit: Int = 100) throws -> [ScanSession] {
        try rows("SELECT payload FROM scans ORDER BY id DESC LIMIT ?", [.integer(Int64(max(1, min(10000, limit))))]).map
        {
            try Codec.decoder().decode(ScanSession.self, from: $0[0].blob!)
        }
    }
    public func nextID() throws -> Int64 {
        let legacy = try rows("SELECT COALESCE(MAX(id),0) FROM entries").first!.first!.integer!
        let native = dl_last_id(nativeDirectory.path)
        guard native >= 0 else { throw DirlumeError.message("Native scan catalog contains an invalid snapshot") }
        let retained = try rows("SELECT value FROM index_metadata WHERE key='entry'").first?.first?.integer ?? 0
        guard max(legacy, native, retained) < Int64.max else {
            throw DirlumeError.message("Index identifier space exhausted")
        }
        return max(legacy, native, retained) + 1
    }
    public func markStale(generation: Int64) throws {
        guard var s = try sessions().first(where: { $0.id == generation }) else { return }
        s.state = .stale
        try save(s)
    }
    public func compact() throws {
        let lease = try acquireScanLease()
        defer {
            flock(lease, LOCK_UN)
            close(lease)
        }
        try lock.withLock {
            try readerLock.withLock {
                try execute("VACUUM")
                try execute("PRAGMA wal_checkpoint(TRUNCATE)")
            }
        }
    }
    public func storage() throws -> IndexStorage {
        func size(_ url: URL) -> Int64 {
            ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        }
        let pins = Set(try rows("SELECT generation FROM pinned_scans").compactMap { $0[0].integer })
        let generations = try sessions(limit: 10000).map { scan in
            GenerationStorage(
                session: scan,
                snapshotBytes: Self.artifactSuffixes.reduce(0) {
                    $0 + size(nativeDirectory.appendingPathComponent("\(scan.id)" + $1))
                }, pinned: pins.contains(scan.id))
        }
        let snapshots =
            (try? FileManager.default.contentsOfDirectory(
                at: nativeDirectory,
                includingPropertiesForKeys: nil)) ?? []
        return IndexStorage(
            catalogBytes: ["", "-wal", "-shm"].reduce(0) { $0 + size(URL(fileURLWithPath: path.path + $1)) },
            snapshotBytes: snapshots.reduce(0) { $0 + size($1) }, generations: generations)
    }
    public func setPinned(generation: Int64, pinned: Bool) throws {
        let lease = try acquireScanLease()
        defer {
            flock(lease, LOCK_UN)
            close(lease)
        }
        if pinned {
            try execute("INSERT OR IGNORE INTO pinned_scans SELECT id FROM scans WHERE id=?", [.integer(generation)])
        } else {
            try execute("DELETE FROM pinned_scans WHERE generation=?", [.integer(generation)])
        }
    }
    public func deleteGeneration(_ generation: Int64, preserving: Set<Int64> = []) throws {
        let lease = try acquireScanLease()
        defer {
            flock(lease, LOCK_UN)
            close(lease)
        }
        try removeGeneration(generation, preserving: preserving)
    }
    public func pruneGenerations(keeping: Int, preserving: Set<Int64> = []) throws {
        guard keeping > 0 else { return }
        let lease = try acquireScanLease()
        defer {
            flock(lease, LOCK_UN)
            close(lease)
        }
        let newest = Set(
            try rows("SELECT id FROM scans ORDER BY id DESC LIMIT ?", [.integer(Int64(keeping))]).compactMap {
                $0[0].integer
            })
        let pins = Set(try rows("SELECT generation FROM pinned_scans").compactMap { $0[0].integer })
        let retained = preserving.union(pins).union(newest)
        var after: Int64 = 0
        while true {
            let page = try rows("SELECT id,payload FROM scans WHERE id>? ORDER BY id LIMIT 256", [.integer(after)])
            if page.isEmpty { break }
            for row in page {
                let id = row[0].integer!
                after = id
                let scan = try Codec.decoder().decode(ScanSession.self, from: row[1].blob!)
                if !retained.contains(id) && scan.state != .running {
                    try removeGeneration(id, preserving: retained)
                }
            }
        }
    }
    func removeGeneration(_ generation: Int64, preserving: Set<Int64>) throws {
        try lock.withLock {
            try readerLock.withLock {
                guard !preserving.contains(generation),
                    try rows("SELECT generation FROM pinned_scans WHERE generation=?", [.integer(generation)]).isEmpty
                else {
                    throw DirlumeError.message(
                        "This scan is pinned or referenced by activity/recovery; keep its history")
                }
                guard try !rows("SELECT id FROM scans WHERE id=?", [.integer(generation)]).isEmpty else {
                    throw DirlumeError.message("This scan generation is no longer stored")
                }
                // Preserve both identifier high-water marks before unlinking any artifacts.
                let highestEntry = try nextID() - 1
                let highestScan = try rows("SELECT COALESCE(MAX(id),0) FROM scans").first!.first!.integer!
                try execute("BEGIN IMMEDIATE")
                do {
                    for (key, value) in [("entry", highestEntry), ("generation", highestScan)] {
                        try execute(
                            "INSERT INTO index_metadata VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=MAX(value,excluded.value)",
                            [.text(key), .integer(value)])
                    }
                    try execute("INSERT OR IGNORE INTO deleted_scans VALUES(?)", [.integer(generation)])
                    for table in ["analyses", "entries"] {
                        try execute("DELETE FROM \(table) WHERE generation=?", [.integer(generation)])
                    }
                    try execute("DELETE FROM scans WHERE id=?", [.integer(generation)])
                    try execute("DELETE FROM pinned_scans WHERE generation=?", [.integer(generation)])
                    try execute("COMMIT")
                } catch {
                    try? execute("ROLLBACK")
                    throw error
                }
                // No statements on these two connections are active while their maps are released.
                let sql = "SELECT dirlume_forget(\(generation))"
                guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK,
                    sqlite3_exec(reader, sql, nil, nil, nil) == SQLITE_OK
                else { throw failure() }
                try unlinkGeneration(generation)
                _ = sqlite3_exec(db, "PRAGMA wal_checkpoint(PASSIVE)", nil, nil, nil)
            }
        }
    }
    func unlinkGeneration(_ generation: Int64) throws {
        for suffix in Self.artifactSuffixes {
            let file = nativeDirectory.appendingPathComponent("\(generation)" + suffix)
            let result = file.path.withCString { unlink($0) }
            if result != 0 && errno != ENOENT { throw Metadata.posix("Remove scan artifact") }
        }
        if FileManager.default.fileExists(atPath: nativeDirectory.path) {
            let fd = try Metadata.openDirectory(FilePath(nativeDirectory))
            defer { close(fd) }
            guard fsync(fd) == 0 else { throw Metadata.posix("Flush scan deletion") }
        }
    }
    func finishDeletions() throws {
        for row in try rows("SELECT generation FROM deleted_scans") {
            try unlinkGeneration(row[0].integer!)
        }
        // These are this collector's unpublished temporary files. The scan lease
        // ensures another writer cannot still be using them.
        guard FileManager.default.fileExists(atPath: nativeDirectory.path) else { return }
        for file in (try? FileManager.default.contentsOfDirectory(at: nativeDirectory, includingPropertiesForKeys: nil))
            ?? []
        {
            let name = file.lastPathComponent
            if name.hasPrefix(".scan-") && name.hasSuffix(".pending") {
                _ = file.path.withCString { unlink($0) }
            }
        }
    }
}
