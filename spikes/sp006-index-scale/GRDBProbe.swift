// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation
import GRDB
import Darwin

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }
func p95(_ values: [Double]) -> Double { values.sorted()[Int(ceil(Double(values.count) * 0.95)) - 1] }
func arg(_ name: String) -> String { let a = CommandLine.arguments; return a[a.firstIndex(of:name)!+1] }
var configuration = Configuration()
configuration.prepareDatabase { db in
    try db.execute(sql: "PRAGMA cache_size=-8192; PRAGMA mmap_size=0")
}
let pool = try DatabasePool(path: arg("--database"), configuration: configuration)
let sql = "SELECT id,name,logical FROM entry WHERE generation=1 AND kind=1 ORDER BY logical DESC,id LIMIT 200"
var samples: [Double] = []
var returned = 0
for _ in 0..<100 {
    let start = now()
    returned = try pool.read { db in try Row.fetchAll(db, sql: sql).count }
    samples.append(now() - start)
}
let migrationStart = now()
var migrator = DatabaseMigrator()
migrator.registerMigration("spike-marker-v1") { db in
    try db.create(table: "grdb_spike_marker") { table in
        table.column("id", .integer).primaryKey()
        table.column("value", .text).notNull()
    }
}
try migrator.migrate(pool)
let migrationMS = now() - migrationStart
let isolation = try pool.read { db -> Bool in
    let before = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_spike_marker")!
    // DatabasePool.read establishes the reader snapshot.
    try pool.writeWithoutTransaction { writer in
        try writer.execute(sql: "INSERT INTO grdb_spike_marker VALUES(1,'isolated')")
    }
    let after = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_spike_marker")!
    return before == after
}
var usage = rusage(); getrusage(RUSAGE_SELF,&usage)
let report: [String:Any] = [
    "dependency":"GRDB.swift","version":"7.11.1","revision":"b83108d10f42680d78f23fe4d4d80fc88dab3212",
    "database_pool_query_rows":returned,"query_count":samples.count,"query_p95_ms":p95(samples),
    "migration_ms":migrationMS,"read_snapshot_isolation":isolation,"peak_rss_bytes":usage.ru_maxrss,
    "scope":"Pool, bounded reads, migration and snapshot isolation on existing generated index; not full GRDB ingestion or observation pipelines"
]
try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:arg("--output")))
print("GRDB bounded query p95 \(p95(samples)) ms")
