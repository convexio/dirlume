// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation

enum Benchmark {
    static func run(store: IndexStore, count: Int, cancellation: Cancellation) throws {
        guard count > 0, count <= 5_000_000, try store.sessions().isEmpty else {
            throw DirlumeError.message("Benchmark requires an empty dedicated index and 1…5,000,000 synthetic entries")
        }
        let lease = try store.acquireScanLease()
        defer {
            flock(lease, LOCK_UN)
            close(lease)
        }
        let root = FilePath("/dirlume-synthetic-corpus")
        var scan = try store.begin(roots: [root])
        var token = try Metadata.token(FilePath("/"))
        token.mode = UInt16(S_IFREG | 0o600)
        token.links = 1
        token.device = -1
        var directory = FileEntry(path: root, token: token)
        directory.kind = .directory
        directory.id = 1
        directory.generation = scan.id
        let start = Date()
        try store.insert([directory])
        var batch: [FileEntry] = []
        for i in 0..<count {
            try cancellation.check()
            token.inode = UInt64(i + 100)
            token.size = Int64((i * 7919) % 10_000_000)
            var e = FileEntry(path: root.appending("file-\(i).bin"), depth: 1, token: token)
            e.id = Int64(i + 2)
            e.generation = scan.id
            e.parentID = 1
            e.logical = token.size
            e.allocated = ((token.size + 4095) / 4096) * 4096
            e.dataFork = token.size
            e.dataAllocated = e.allocated
            batch.append(e)
            if batch.count == 256 {
                try store.insert(batch)
                batch.removeAll(keepingCapacity: true)
            }
        }
        if !batch.isEmpty { try store.insert(batch) }
        let ingest = Date().timeIntervalSince(start)
        let aggregateStart = Date()
        try store.aggregate(generation: scan.id)
        let aggregate = Date().timeIntervalSince(aggregateStart)
        scan.entries = Int64(count + 1)
        scan.state = .completed
        scan.finished = Date()
        try store.save(scan)
        var times: [Double] = []
        for _ in 0..<100 {
            var q = EntryQuery(generation: scan.id, parentID: 1)
            q.limit = 200
            let t = Date()
            _ = try store.page(q)
            times.append(Date().timeIntervalSince(t) * 1000)
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let report: [String: Any] = [
            "schemaVersion": 1, "syntheticEntries": count, "ingestSeconds": ingest, "aggregateSeconds": aggregate,
            "navigationP95Milliseconds": times.sorted()[94], "peakResidentBytes": usage.ru_maxrss,
            "databaseBytes": (try FileManager.default.attributesOfItem(atPath: store.path.path)[.size] as? Int64) ?? 0,
            "os": ProcessInfo.processInfo.operatingSystemVersionString, "architecture": "arm64",
            "scope":
                "Production schema and bounded query benchmark; synthetic wide directory. This is not a full-app/provider/real-filesystem acceptance measurement.",
        ]
        print(
            String(
                decoding: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
                as: UTF8.self))
    }
}
