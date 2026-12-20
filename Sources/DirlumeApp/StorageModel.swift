// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import FilesystemIndex
import Observation

/// Saved scans: storage usage, automatic retention and compaction, pinning and deletion.
@MainActor @Observable final class StorageModel: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    var info: IndexStorage?
    var showStorage = false

    func refresh() {
        let store = app.store
        app.perform(
            "Reading saved scans…", usesEvidence: false,
            work: { _ in try store.storage() }, completion: { self.info = $0 })
    }
    func setPinned(_ scan: GenerationStorage, pinned: Bool) {
        let store = app.store
        app.perform(
            "Saving…", usesEvidence: false, mutating: true,
            work: { _ in
                try store.setPinned(generation: scan.id, pinned: pinned)
                return try store.storage()
            }, completion: { self.info = $0 })
    }
    /// Scans that must not be deleted: the open scan, the latest usable cache and unresolved recovery generations.
    func isDeletable(_ scan: GenerationStorage) -> Bool {
        guard let info else { return false }
        return !scan.pinned && !ScanController.recoveryGenerations(app.activity.records).contains(scan.id)
            && app.session?.id != scan.id
            && info.generations.first(where: { ScanController.usableCache($0.session) })?.id != scan.id
    }
    func removeScan(_ generation: Int64) {
        let app = app!
        let store = app.store
        let executor = app.executor
        app.perform(
            "Deleting scan…", usesEvidence: false, mutating: true,
            work: { _ in
                var referenced = ScanController.recoveryGenerations(try executor.records())
                if let latest = try store.sessions().first(where: { ScanController.usableCache($0) }) {
                    referenced.insert(latest.id)
                }
                try store.deleteGeneration(generation, preserving: referenced)
                // Deleting a scan leaves unused catalog pages; reclaim them right away.
                try store.compact()
                return (try store.sessions(), try store.storage())
            },
            completion: {
                app.sessions = $0.0
                self.info = $0.1
                if app.session?.id == generation {
                    app.session = app.sessions.first
                    app.tasks.track { await app.browser.load() }
                }
                app.status = ""
            })
    }
    /// Removes scans beyond the retention count, then compacts the catalog if anything was removed.
    nonisolated static func prune(store: IndexStore, keeping: Int, preserving: Set<Int64>) throws {
        let before = try store.sessions(limit: 10000).count
        try store.pruneGenerations(keeping: keeping, preserving: preserving)
        if try store.sessions(limit: 10000).count < before { try store.compact() }
    }
    /// Applies the retention setting; runs automatically when the setting changes.
    func applyRetention() {
        let app = app!
        let store = app.store
        let executor = app.executor
        let retention = app.preferences.scanRetention
        let selected = app.session?.id
        app.perform(
            "Removing older scans…", usesEvidence: false, mutating: true,
            work: { _ in
                var preserved = ScanController.recoveryGenerations(try executor.records())
                if let latest = try store.sessions().first(where: { ScanController.usableCache($0) }) {
                    preserved.insert(latest.id)
                }
                if let selected { preserved.insert(selected) }
                try Self.prune(store: store, keeping: retention, preserving: preserved)
                return (try store.sessions(), try store.storage())
            },
            completion: {
                app.sessions = $0.0
                self.info = $0.1
            })
    }
}
