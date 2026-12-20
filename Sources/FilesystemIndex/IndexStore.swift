// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import Darwin
import DirlumeCore
import Foundation
import NativeIndex

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Serial, bounded statements on a FULLMUTEX connection. No UI thread calls into this store.
/// Extensions: Schema (DDL/migration), Lifecycle (sessions, recovery, retention),
/// Browse (pages, walks, totals), Analyses, LegacyRows (`entries` table writes).
public final class IndexStore: @unchecked Sendable {
    let lock = NSRecursiveLock()
    let db: OpaquePointer
    let reader: OpaquePointer
    let readerLock = NSRecursiveLock()
    var legacyIndexesReady = false
    public let path: URL
    public var nativeDirectory: URL { path.appendingPathExtension("scans") }
    public init(path: URL, recoverInterrupted: Bool = true) throws {
        self.path = path
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        db = try Self.open(path, flags: SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE)
        do { reader = try Self.open(path, flags: SQLITE_OPEN_READWRITE) } catch {
            sqlite3_close(db)
            throw error
        }
        sqlite3_exec(reader, "PRAGMA cache_size=-4096; PRAGMA mmap_size=0", nil, nil, nil)
        try execute(
            "PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA cache_size=-8192; PRAGMA mmap_size=0; PRAGMA foreign_keys=ON"
        )
        try createSchema()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        // No unfinished generation is silently promoted after relaunch.
        if recoverInterrupted, let lease = try? acquireScanLease() {
            defer {
                flock(lease, LOCK_UN)
                close(lease)
            }
            try recoverInterruptedScans(cleanArtifacts: true)
        }
    }
    /// A read-only view of an existing catalog: one connection, no DDL,
    /// permission changes or recovery. Writes through it fail.
    private init(readingFrom store: IndexStore) throws {
        path = store.path
        db = try Self.open(path, flags: SQLITE_OPEN_READONLY)
        reader = db
    }
    deinit {
        if reader != db { sqlite3_close(reader) }
        sqlite3_close(db)
    }
    private static func open(_ path: URL, flags: Int32) throws -> OpaquePointer {
        var connection: OpaquePointer?
        guard sqlite3_open_v2(path.path, &connection, flags | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let connection
        else {
            sqlite3_close(connection)
            throw DirlumeError.message("Cannot open index")
        }
        sqlite3_busy_timeout(connection, 2000)
        guard dl_register(connection, path.appendingPathExtension("scans").path) == SQLITE_OK else {
            sqlite3_close(connection)
            throw DirlumeError.message("Cannot register native scan index")
        }
        return connection
    }
    enum Value {
        case integer(Int64)
        case text(String)
        case blob(Data)
        case null
        var integer: Int64? { if case .integer(let n) = self { n } else { nil } }
        var blob: Data? { if case .blob(let b) = self { b } else { nil } }
    }
    func statement(_ sql: String, _ args: [Value], connection: OpaquePointer? = nil) throws -> OpaquePointer {
        let handle = connection ?? db
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &s, nil) == SQLITE_OK, let s else { throw failure(handle) }
        bind(args, to: s)
        return s
    }
    func bind(_ args: [Value], to s: OpaquePointer) {
        for (i, v) in args.enumerated() {
            let n = Int32(i + 1)
            switch v {
            case .integer(let x): sqlite3_bind_int64(s, n, x)
            case .text(let x): sqlite3_bind_text(s, n, x, -1, transient)
            case .blob(let x):
                _ = x.withUnsafeBytes { sqlite3_bind_blob(s, n, $0.baseAddress, Int32(x.count), transient) }
            case .null: sqlite3_bind_null(s, n)
            }
        }
    }
    func failure(_ connection: OpaquePointer? = nil) -> DirlumeError {
        .message("Index: \(String(cString: sqlite3_errmsg(connection ?? db)))")
    }
    func execute(_ sql: String, _ args: [Value] = []) throws {
        try lock.withLock {
            if args.isEmpty {
                guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
                return
            }
            let s = try statement(sql, args)
            defer { sqlite3_finalize(s) }
            guard sqlite3_step(s) == SQLITE_DONE else { throw failure() }
        }
    }
    func rows(_ sql: String, _ args: [Value] = []) throws -> [[Value]] {
        try readerLock.withLock {
            let s = try statement(sql, args, connection: reader)
            defer { sqlite3_finalize(s) }
            var out: [[Value]] = []
            while true {
                let result = sqlite3_step(s)
                if result == SQLITE_DONE { break }
                guard result == SQLITE_ROW else { throw failure(reader) }
                out.append(
                    (0..<sqlite3_column_count(s)).map { c in
                        switch sqlite3_column_type(s, c) {
                        case SQLITE_INTEGER: .integer(sqlite3_column_int64(s, c))
                        case SQLITE_TEXT: .text(String(cString: sqlite3_column_text(s, c)))
                        case SQLITE_BLOB:
                            .blob(Data(bytes: sqlite3_column_blob(s, c), count: Int(sqlite3_column_bytes(s, c))))
                        default: .null
                        }
                    })
            }
            return out
        }
    }
    public func withReadSnapshot<T>(_ body: (IndexStore) throws -> T) throws -> T {
        // Export owns a separate reader so its consistent WAL snapshot does not
        // monopolize the explorer's bounded query connection.
        let snapshot = try IndexStore(readingFrom: self)
        return try snapshot.readerLock.withLock {
            guard sqlite3_exec(snapshot.reader, "BEGIN DEFERRED", nil, nil, nil) == SQLITE_OK else {
                throw snapshot.failure()
            }
            defer { sqlite3_exec(snapshot.reader, "ROLLBACK", nil, nil, nil) }
            return try body(snapshot)
        }
    }
}
