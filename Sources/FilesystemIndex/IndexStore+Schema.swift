// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CSQLite
import DirlumeCore
import Foundation

extension IndexStore {
    /// Schema 3: native snapshots are exposed through `dirlume_native`; legacy
    /// `entries` rows (older collectors, annotations) override them in `scan_entries`.
    func createSchema() throws {
        let version = try rows("PRAGMA user_version").first?.first?.integer ?? 0
        guard version <= 3 else { throw DirlumeError.message("Index is from a newer Dirlume version") }
        try execute(
            """
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS scans(id INTEGER PRIMARY KEY, payload BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS entries(
              id INTEGER PRIMARY KEY, generation INTEGER NOT NULL, parent INTEGER, depth INTEGER NOT NULL,
              path BLOB NOT NULL, name BLOB NOT NULL, display TEXT NOT NULL, kind TEXT NOT NULL,
              object TEXT, logical INTEGER NOT NULL DEFAULT 0, allocated INTEGER NOT NULL DEFAULT 0,
              data INTEGER NOT NULL DEFAULT 0, count INTEGER NOT NULL DEFAULT 0, unknown INTEGER NOT NULL DEFAULT 0,
              owner INTEGER NOT NULL DEFAULT 1, payload BLOB NOT NULL, UNIQUE(generation,path));
            CREATE TABLE IF NOT EXISTS analyses(generation INTEGER NOT NULL, entry INTEGER NOT NULL, kind TEXT NOT NULL, label TEXT NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(generation,entry,kind));
            CREATE INDEX IF NOT EXISTS analysis_labels ON analyses(generation,kind,label,entry);
            CREATE TABLE IF NOT EXISTS index_metadata(key TEXT PRIMARY KEY,value INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS deleted_scans(generation INTEGER PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS pinned_scans(generation INTEGER PRIMARY KEY);
            \(version < 3 ? "DROP VIEW IF EXISTS scan_entries;" : "")
            CREATE VIEW IF NOT EXISTS scan_entries AS
              SELECT *,json_extract(CAST(payload AS TEXT),'$.filesystem') AS filesystem FROM entries
              UNION ALL SELECT id,generation,parent,depth,path,name,display,kind,object,logical,allocated,data,count,unknown,owner,payload,filesystem
              FROM dirlume_native n WHERE NOT EXISTS(SELECT 1 FROM entries e WHERE e.id=n.id)
                AND NOT EXISTS(SELECT 1 FROM deleted_scans d WHERE d.generation=n.generation);
            PRAGMA user_version=3;
            COMMIT;
            """)
    }
    /// Browse indexes for legacy rows; created on the first legacy write only.
    func ensureLegacyIndexes() throws {
        guard !legacyIndexesReady else { return }
        try execute(
            """
            BEGIN IMMEDIATE;
            CREATE INDEX IF NOT EXISTS children ON entries(generation,parent,logical DESC,id ASC);
            CREATE INDEX IF NOT EXISTS allocated_children ON entries(generation,parent,allocated DESC,id ASC);
            CREATE INDEX IF NOT EXISTS largest ON entries(generation,kind,logical DESC,id ASC);
            CREATE INDEX IF NOT EXISTS duplicate_sizes ON entries(generation,kind,owner,data,id);
            CREATE INDEX IF NOT EXISTS raw_paths ON entries(generation,path);
            CREATE INDEX IF NOT EXISTS objects ON entries(generation,object,path);
            CREATE INDEX IF NOT EXISTS depth_index ON entries(generation,depth);
            COMMIT;
            """)
        legacyIndexesReady = true
    }
}
