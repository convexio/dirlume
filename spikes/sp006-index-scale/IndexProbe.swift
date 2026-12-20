// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation
import SQLite3
import Darwin

// Experimental persistent-index workload, independent of production targets.
let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }
func peakRSS() -> Int64 { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Int64(r.ru_maxrss) }
func percentile(_ values: [Double], _ p: Double) -> Double {
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, Int(ceil(Double(sorted.count) * p)) - 1)]
}
final class DB: @unchecked Sendable {
    let raw: OpaquePointer
    init(_ path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw NSError(domain: "SQLite", code: 1)
        }
        raw = handle!
        sqlite3_busy_timeout(raw, 5000)
    }
    deinit { sqlite3_close(raw) }
    func execute(_ sql: String) throws {
        let result = sqlite3_exec(raw, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw NSError(domain: "SQLite", code: Int(result), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(raw))]) }
    }
    func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(raw, sql, -1, &statement, nil) == SQLITE_OK else {
            throw NSError(domain: "SQLite", code: 2, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(raw))])
        }
        return statement!
    }
    func rows(_ sql: String) throws -> [[String]] {
        let s = try prepare(sql); defer { sqlite3_finalize(s) }
        var result: [[String]] = []
        while sqlite3_step(s) == SQLITE_ROW {
            result.append((0..<sqlite3_column_count(s)).map { i in
                sqlite3_column_text(s, i).map { String(cString: $0) } ?? ""
            })
        }
        guard sqlite3_errcode(raw) == SQLITE_OK || sqlite3_errcode(raw) == SQLITE_DONE else { throw NSError(domain: "SQLite", code: Int(sqlite3_errcode(raw))) }
        return result
    }
    func integer(_ sql: String) throws -> Int64 { Int64(try rows(sql).first?.first ?? "0") ?? 0 }
}
struct Tile { var id: Int64; var weight: Double; var x: Double; var y: Double; var w: Double; var h: Double }
func layout(_ weights: [Double], _ ids: [Int64], x: Double = 0, y: Double = 0, w: Double = 1200, h: Double = 800) -> [Tile] {
    guard !weights.isEmpty else { return [] }
    var prefix = [0.0]; prefix.reserveCapacity(weights.count + 1)
    for weight in weights { prefix.append(prefix.last! + weight) }
    var result: [Tile] = []; result.reserveCapacity(weights.count)
    func split(_ low: Int, _ high: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        if high - low == 1 { result.append(Tile(id: ids[low], weight: weights[low], x: x, y: y, w: w, h: h)); return }
        let total = prefix[high] - prefix[low], target = prefix[low] + total / 2
        var lo = low + 1, hi = high - 1
        while lo < hi { let mid = (lo + hi) / 2; if prefix[mid] < target { lo = mid + 1 } else { hi = mid } }
        var cut = lo
        if cut > low + 1 && abs(prefix[cut - 1] - target) < abs(prefix[cut] - target) { cut -= 1 }
        let fraction = (prefix[cut] - prefix[low]) / total
        if w >= h {
            split(low, cut, x, y, w * fraction, h); split(cut, high, x + w * fraction, y, w * (1 - fraction), h)
        } else {
            split(low, cut, x, y, w, h * fraction); split(cut, high, x, y + h * fraction, w, h * (1 - fraction))
        }
    }
    split(0, weights.count, x, y, w, h)
    return result
}
final class Shared: @unchecked Sendable {
    let lock = NSLock()
    var done = false
    var errors: [String] = []
    var commits = 0
    func finish(_ error: String? = nil) { lock.lock(); done = true; if let error { errors.append(error) }; lock.unlock() }
    func isDone() -> Bool { lock.lock(); defer { lock.unlock() }; return done }
    func commit() { lock.lock(); commits += 1; lock.unlock() }
}
final class CancelFlag: @unchecked Sendable {
    let lock = NSLock(); var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    func value() -> Int32 { lock.lock(); defer { lock.unlock() }; return cancelled ? 1 : 0 }
}
func args(_ name: String) -> String {
    let a = CommandLine.arguments
    return a[a.firstIndex(of: name)! + 1]
}
let path = args("--database"), count = Int(args("--entries"))!, output = args("--output")
let db = try DB(path)
try db.execute("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA cache_size=-32768; PRAGMA mmap_size=0; PRAGMA temp_store=FILE; PRAGMA wal_autocheckpoint=2000")
let directoryCount = count / 100
let wideParent = 514
func parent(_ directory: Int) -> Int {
    if directory == 1 { return 0 }
    if directory <= 513 { return directory - 1 }
    if directory == 514 { return 1 }
    let computed = max(1, (directory - 515) / 10 + 1)
    return computed == wideParent ? 1 : computed
}
let schemaStart = now()
try db.execute("""
CREATE TABLE entry(
 id INTEGER PRIMARY KEY, generation INTEGER NOT NULL, volume INTEGER NOT NULL, parent_id INTEGER NOT NULL,
 kind INTEGER NOT NULL, name TEXT NOT NULL COLLATE BINARY,
 logical INTEGER NOT NULL, allocated INTEGER NOT NULL, object_id INTEGER NOT NULL,
 mtime_ns INTEGER NOT NULL, ctime_ns INTEGER NOT NULL, flags INTEGER NOT NULL,
 classification INTEGER NOT NULL, policy INTEGER NOT NULL, snapshot_state INTEGER NOT NULL, dirty INTEGER NOT NULL DEFAULT 0);
CREATE TABLE aggregate(id INTEGER PRIMARY KEY, logical INTEGER NOT NULL DEFAULT 0, allocated INTEGER NOT NULL DEFAULT 0,
 files INTEGER NOT NULL DEFAULT 0, unknowns INTEGER NOT NULL DEFAULT 0, dirty INTEGER NOT NULL DEFAULT 0);
CREATE TABLE selected_root(id INTEGER PRIMARY KEY);
INSERT INTO selected_root VALUES(1),(514),(1000);
""")
let insert = try db.prepare("INSERT INTO entry VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0)")
let ingestStart = now()
for i in 1...count {
    if (i - 1) % 10_000 == 0 { try db.execute("BEGIN IMMEDIATE") }
    let isDirectory = i <= directoryCount
    let p = isDirectory ? parent(i) : (i % 3 == 0 ? wideParent : 1 + ((i - directoryCount) % directoryCount))
    let objectID = !isDirectory && i % 100 == 0 ? i - 1 : i
    let logical = isDirectory ? 0 : (objectID % 997 == 0 ? 1_073_741_824 + objectID : (objectID * 7919) % 1_048_576)
    let allocated = objectID % 20 == 0 ? min(logical, 4096) : ((logical + 4095) / 4096) * 4096
    let name = i % 10 == 0 ? String(repeating: "測定_é_👩🏽‍💻_", count: 4) + String(i) : (isDirectory ? "directory-" : "file-") + String(i)
    let ints = [i, 1, 1, p, isDirectory ? 0 : 1]
    for (offset, value) in ints.enumerated() { sqlite3_bind_int64(insert, Int32(offset + 1), Int64(value)) }
    sqlite3_bind_text(insert, 6, name, -1, transient)
    let rest = [logical, allocated, objectID, objectID * 1000, objectID * 1000 + 1, objectID % 4, i % 8, i % 4, i % 3]
    for (offset, value) in rest.enumerated() { sqlite3_bind_int64(insert, Int32(offset + 7), Int64(value)) }
    guard sqlite3_step(insert) == SQLITE_DONE else { fatalError("insert failed") }
    sqlite3_reset(insert); sqlite3_clear_bindings(insert)
    if i % 10_000 == 0 || i == count { try db.execute("COMMIT") }
}
sqlite3_finalize(insert)
let ingestMilliseconds = now() - ingestStart
let ingestRSS = peakRSS()
let indexStart = now()
try db.execute("""
CREATE INDEX children_size ON entry(generation,parent_id,logical DESC,id);
CREATE INDEX children_name ON entry(generation,parent_id,name,id);
CREATE INDEX largest ON entry(generation,kind,logical DESC,id);
CREATE INDEX filtered ON entry(generation,kind,classification,policy,logical DESC,id);
CREATE INDEX directories ON entry(generation,kind,id,parent_id);
ANALYZE;
""")
let indexMilliseconds = now() - indexStart
let indexRSS = peakRSS()
let aggregateStart = now()
try db.execute("""
INSERT INTO aggregate(id) SELECT id FROM entry WHERE kind=0;
INSERT OR REPLACE INTO aggregate(id,logical,allocated,files,unknowns)
SELECT parent_id,SUM(logical),SUM(allocated),COUNT(*),SUM(policy=3) FROM entry WHERE kind=1 GROUP BY parent_id;
""")
let rollup = try db.prepare("""
UPDATE aggregate SET logical=logical+(SELECT logical FROM aggregate WHERE id=?),
 allocated=allocated+(SELECT allocated FROM aggregate WHERE id=?),
 files=files+(SELECT files FROM aggregate WHERE id=?),
 unknowns=unknowns+(SELECT unknowns FROM aggregate WHERE id=?) WHERE id=?
""")
try db.execute("BEGIN IMMEDIATE")
for directory in stride(from: directoryCount, through: 2, by: -1) {
    for index in 1...4 { sqlite3_bind_int64(rollup, Int32(index), Int64(directory)) }
    sqlite3_bind_int64(rollup, 5, Int64(parent(directory)))
    guard sqlite3_step(rollup) == SQLITE_DONE else { fatalError("rollup failed") }
    sqlite3_reset(rollup)
}
sqlite3_finalize(rollup); try db.execute("COMMIT")
let aggregateMilliseconds = now() - aggregateStart
let aggregateCorrect = try db.integer("SELECT logical FROM aggregate WHERE id=1") == db.integer("SELECT SUM(logical) FROM entry WHERE kind=1")
let fileCountCorrect = try db.integer("SELECT files FROM aggregate WHERE id=1") == Int64(count - directoryCount)
let wideAggregateCorrect = try db.integer("SELECT logical FROM aggregate WHERE id=514") == db.integer("SELECT SUM(logical) FROM entry WHERE generation=1 AND parent_id=514")
let tiedKeyControl = try db.rows("""
WITH t(logical,id) AS (VALUES(10,1),(10,2),(10,3),(9,4))
SELECT id FROM t WHERE logical<=10 AND (logical<10 OR id>1) ORDER BY logical DESC,id
""").map{$0[0]} == ["2","3","4"]
let overlapNaive = try db.integer("SELECT SUM(files) FROM aggregate WHERE id IN(SELECT id FROM selected_root)")
let uniqueSelectedFiles = try db.integer("SELECT files FROM aggregate WHERE id=1")
let queries: [(String,String)] = [
 ("folder_size_page", "SELECT id,name,logical,policy FROM entry WHERE generation=1 AND parent_id=514 ORDER BY logical DESC,id LIMIT 200"),
 ("folder_name_page", "SELECT id,name,logical,policy FROM entry WHERE generation=1 AND parent_id=514 ORDER BY name,id LIMIT 200"),
 ("largest_page", "SELECT id,name,logical FROM entry WHERE generation=1 AND kind=1 ORDER BY logical DESC,id LIMIT 200"),
 ("filtered_page", "SELECT id,name,logical FROM entry WHERE generation=1 AND kind=1 AND classification=3 AND policy=3 ORDER BY logical DESC,id LIMIT 200"),
 ("keyset_late_page", "SELECT id,name,logical FROM entry WHERE generation=1 AND parent_id=514 AND logical<=500000 AND (logical<500000 OR id>250000) ORDER BY logical DESC,id LIMIT 200"),
 ("offset_250k_page", "SELECT id,name,logical FROM entry WHERE generation=1 AND parent_id=514 ORDER BY logical DESC,id LIMIT 200 OFFSET 250000"),
 ("aggregate_lookup", "SELECT logical,allocated,files,unknowns FROM aggregate WHERE id=514"),
 ("wide_subtree_raw_sum", "SELECT SUM(logical),COUNT(*) FROM entry WHERE generation=1 AND parent_id=514 AND kind=1"),
 ("wide_covering_sum", "SELECT SUM(logical) FROM entry INDEXED BY children_size WHERE generation=1 AND parent_id=514")
]
var timings: [String:Any] = [:], plans: [String:Any] = [:]
for (name, sql) in queries {
    var samples: [Double] = [], returned = 0
    // First sample is merely first-connection/cache-relative, never labelled disk-cold.
    let trials = name == "wide_subtree_raw_sum" || name == "wide_covering_sum" || name == "offset_250k_page" ? 4 : 31
    for _ in 0..<trials { let start = now(); returned = try db.rows(sql).count; samples.append(now() - start) }
    timings[name] = ["first_ms": samples[0], "warm_samples":trials-1,"p50_ms": percentile(Array(samples.dropFirst()), 0.5), "p95_ms": percentile(Array(samples.dropFirst()), 0.95), "rows": returned]
    plans[name] = try db.rows("EXPLAIN QUERY PLAN " + sql)
}
let deltaStart = now()
let fileID = directoryCount + 1
let fileParent = fileID % 3 == 0 ? wideParent : 1 + ((fileID - directoryCount) % directoryCount)
let rootBefore = try db.integer("SELECT logical FROM aggregate WHERE id=1")
try db.execute("BEGIN IMMEDIATE; UPDATE entry SET logical=logical+4096,dirty=1 WHERE id=\(fileID)")
var ancestor = fileParent, touched = 0
while ancestor != 0 {
    try db.execute("UPDATE aggregate SET logical=logical+4096,dirty=1 WHERE id=\(ancestor)")
    ancestor = parent(ancestor); touched += 1
}
try db.execute("COMMIT")
let deltaMilliseconds = now() - deltaStart
let deltaCorrect = try db.integer("SELECT logical FROM aggregate WHERE id=1") == rootBefore + 4096
let subtreeSQL = """
WITH RECURSIVE d(id) AS (
 SELECT 2 UNION ALL SELECT e.id FROM entry e JOIN d ON e.parent_id=d.id WHERE e.generation=1 AND e.kind=0
) SELECT SUM(e.logical),COUNT(*) FROM entry e JOIN d ON e.parent_id=d.id WHERE e.generation=1 AND e.kind=1
"""
let recursiveStart = now(); let recursiveResult = try db.rows(subtreeSQL); let recursiveMilliseconds = now() - recursiveStart
let readerStart = now()
let shared = Shared()
let writerGroup = DispatchGroup(); writerGroup.enter()
DispatchQueue.global().async {
    defer { writerGroup.leave() }
    do {
        let writer = try DB(path)
        try writer.execute("PRAGMA cache_size=-8192; PRAGMA mmap_size=0")
        for batch in 0..<50 {
            try writer.execute("BEGIN IMMEDIATE")
            let lower = count + 1 + batch * 1000, upper = lower + 999
            try writer.execute("""
            WITH RECURSIVE n(x) AS (SELECT \(lower) UNION ALL SELECT x+1 FROM n WHERE x<\(upper))
            INSERT INTO entry SELECT x,2,1,CASE WHEN x=\(count+1) THEN 0 ELSE \(count+1) END,
             CASE WHEN x=\(count+1) THEN 0 ELSE 1 END,'new-generation-'||x,
             CASE WHEN x=\(count+1) THEN 0 ELSE 4096 END,
             CASE WHEN x=\(count+1) THEN 0 ELSE 4096 END,x,0,0,0,1,0,0,0 FROM n;
            """)
            try writer.execute("COMMIT"); shared.commit()
            Thread.sleep(forTimeInterval: 0.002)
        }
        shared.finish()
    } catch { shared.finish(String(describing: error)) }
}
var readSamples: [Double] = []
repeat {
    let start = now(); let rows = try db.rows(queries[2].1); readSamples.append(now() - start)
    assert(rows.count == 200)
    Thread.sleep(forTimeInterval: 0.001)
} while !shared.isDone()
writerGroup.wait()
let concurrentMilliseconds = now() - readerStart
let generationIsolation = try db.integer("SELECT COUNT(*) FROM entry WHERE generation=1") == Int64(count)
let flag = CancelFlag()
sqlite3_progress_handler(db.raw, 1000, { pointer in
    Unmanaged<CancelFlag>.fromOpaque(pointer!).takeUnretainedValue().value()
}, Unmanaged.passUnretained(flag).toOpaque())
DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { flag.cancel() }
let cancelStart = now()
let cancelSQL = "WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x<1000000000) SELECT SUM(x) FROM n"
let cancelResult = sqlite3_exec(db.raw, cancelSQL, nil, nil, nil)
let cancelMilliseconds = now() - cancelStart
sqlite3_progress_handler(db.raw, 0, nil, nil)
let treemapRows = try db.rows("SELECT id,logical FROM entry WHERE generation=1 AND parent_id=514 ORDER BY logical DESC,id LIMIT 2047")
var weights = treemapRows.map { Double($0[1])! }, ids = treemapRows.map { Int64($0[0])! }
let wideTotal = try db.integer("SELECT SUM(logical) FROM entry WHERE generation=1 AND parent_id=514")
let remainder = Double(wideTotal) - weights.reduce(0,+)
if remainder > 0 { weights.append(remainder); ids.append(-1) }
var layoutSamples: [Double] = [], hitSamples: [Double] = [], tiles: [Tile] = []
for _ in 0..<100 {
    let start = now(); tiles = layout(weights,ids); layoutSamples.append(now() - start)
    let hitStart = now()
    for p in 0..<100 {
        let x = Double(p * 79 % 1200), y = Double(p * 53 % 800)
        _ = tiles.first { x >= $0.x && x <= $0.x + $0.w && y >= $0.y && y <= $0.y + $0.h }
    }
    hitSamples.append((now() - hitStart) / 100)
}
let area = tiles.reduce(0) { $0 + $1.w * $1.h }
let geometryCorrect = tiles.count == weights.count && abs(area - 960_000) < 0.001 && tiles.allSatisfy { $0.w >= 0 && $0.h >= 0 && $0.x >= -0.0001 && $0.y >= -0.0001 && $0.x + $0.w <= 1200.0001 && $0.y + $0.h <= 800.0001 }
try db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
let size = (try FileManager.default.attributesOfItem(atPath: path)[.size] as! NSNumber).int64Value
let report: [String:Any] = [
 "schema_version":1, "entries":count,"directories":directoryCount,
 "fixture":["kind":"generated database rows; no filesystem enumeration","deep_chain_depth":512,"wide_parent":514,"long_unicode_name_fraction":0.1,"hardlink_like_object_fraction":0.01,"selected_overlapping_roots":[1,514,1000],"generation":1],
 "sqlite_version":String(cString: sqlite3_libversion()),"sqlite_source_id":String(cString: sqlite3_sourceid()),
 "config":["journal_mode":"WAL","synchronous":"NORMAL","main_cache_KiB":32768,"writer_cache_KiB":8192,"mmap_size":0,"temp_store":"FILE","ingest_batch_rows":10000,"query_page_rows":200],
 "ingest_ms":ingestMilliseconds,"index_ms":indexMilliseconds,"aggregate_build_ms":aggregateMilliseconds,"schema_ms":ingestStart-schemaStart,
 "aggregate_correct":aggregateCorrect,"file_count_correct":fileCountCorrect,"wide_aggregate_correct":wideAggregateCorrect,"tied_key_control":tiedKeyControl,"query_timings":timings,"query_plans":plans,
 "overlapping_roots":["naive_visits":overlapNaive,"normalized_root_files":uniqueSelectedFiles,"canonical_roots":[1]],
 "delta_invalidation":["milliseconds":deltaMilliseconds,"ancestor_rows":touched,"correct":deltaCorrect],
 "recursive_subtree":["milliseconds":recursiveMilliseconds,"result":recursiveResult,"root":2],
 "concurrent_ingest":["milliseconds":concurrentMilliseconds,"commits":shared.commits,"new_rows":50000,"read_samples":readSamples.count,"read_p95_ms":percentile(readSamples,0.95),"generation_isolation":generationIsolation,"errors":shared.errors],
 "cancellation":["milliseconds":cancelMilliseconds,"sqlite_code":cancelResult,"expected_code":SQLITE_INTERRUPT,"progress_interval":1000,"requested_after_ms":50],
 "treemap":["visible_nodes":tiles.count,"hidden_remainder_bytes":remainder,"layout_p95_ms":percentile(layoutSamples,0.95),"hit_test_p95_ms":percentile(hitSamples,0.95),"geometry_correct":geometryCorrect,"scope_total_bytes":wideTotal],
 "database_bytes":size,"process_peak_rss_bytes":peakRSS(),"peak_after_ingest_bytes":ingestRSS,"peak_after_indexes_bytes":indexRSS,"elapsed_ms":now()-schemaStart,
 "limits":["warm query/cache-relative first samples; not disk-cold","raw SQLite adapter, not GRDB","representative row schema; not all normalized observation tables","layout/hit testing is headless, not input-to-display or accessibility latency","dirty ancestor delta is fixture-local, not a live filesystem rescan"]
]
try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:output))
print("completed \(count) entries; \(size) bytes; peak RSS \(peakRSS())")
