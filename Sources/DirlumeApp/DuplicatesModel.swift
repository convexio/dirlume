// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import DuplicateAnalysis
import Observation

/// Persisted exact-content duplicate groups, their pages and the copy retained in each group.
@MainActor @Observable final class DuplicatesModel: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    var result: DuplicateResult?
    /// Group ID → entry ID of the copy the user intends to keep.
    var retained: [String: Int64] = [:]

    func reset() {
        result = nil
        retained = [:]
    }
    func analyze() {
        let app = app!
        guard let session = app.session else { return }
        let store = app.store
        app.perform(
            "Finding duplicates…",
            work: { cancel in
                try IndexedDuplicateAnalyzer.analyze(store: store, generation: session.id, cancellation: cancel)
            },
            completion: {
                self.result = $0
                app.workspace = .duplicates
                app.status =
                    $0.complete ? "" : "Some files couldn’t be compared."
            })
    }
    func nextGroups(after: String = "") {
        let app = app!
        guard let session = app.session else { return }
        let store = app.store
        app.perform(
            "Loading…",
            work: { _ in try IndexedDuplicateAnalyzer.page(store: store, generation: session.id, after: after) },
            completion: {
                self.result = $0
                self.retained = [:]
            })
    }
    func members(groupID: String, after: Int64 = 0) {
        let app = app!
        guard let session = app.session else { return }
        let store = app.store
        app.perform(
            "Loading…",
            work: { _ in
                try IndexedDuplicateAnalyzer.group(store: store, generation: session.id, label: groupID, after: after)
            },
            completion: { group in
                guard let index = self.result?.groups.firstIndex(where: { $0.id == groupID }) else { return }
                self.result?.groups[index] = group
                self.retained.removeValue(forKey: groupID)
            })
    }
}
