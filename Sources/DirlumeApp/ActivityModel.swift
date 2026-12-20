// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import Classification
import DirlumeCore
import Foundation
import Observation

/// Reviewed action plans, their execution and the journal of per-operation outcomes and restores.
@MainActor @Observable final class ActivityModel: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    var records: [ExecutionRecord] = []
    var pendingPlan: ActionPlan?

    func planTrash(_ entries: [FileEntry], retained: [FileEntry] = []) {
        let app = app!
        guard let session = app.session, !app.usingCachedResults, !app.scanner.scanning, session.state != .stale,
            (entries + retained).allSatisfy({ $0.generation == session.id })
        else {
            app.error = "Rescan and select targets from the current generation before planning cleanup"
            return
        }
        let protected = app.preferences.protectedRoots + [FilePath(app.support)]
        let bindings = app.preferences.bindings
        let executor = app.executor
        app.perform(
            "Preparing review…",
            work: { cancel in
                try Classifier(bindings: bindings).assertDirectTrashAllowed(entries.map(\.path), cancellation: cancel)
                return try PlanBuilder(protectedRoots: protected + executor.recoveryRoots()).trash(
                    entries: entries, retained: retained, generation: session.id, cancellation: cancel)
            }, completion: { self.pendingPlan = $0 })
    }
    func planTimeMachine(excluded: Bool) {
        let app = app!
        guard !app.usingCachedResults, let entry = app.inspector.inspected, let session = app.session else { return }
        app.perform(
            "Preparing review…",
            work: { _ in
                try PlanBuilder(protectedRoots: []).timeMachine(
                    entry: entry, excluded: excluded, generation: session.id)
            }, completion: { self.pendingPlan = $0 })
    }
    func execute(_ plan: ActionPlan) {
        let app = app!
        guard !app.usingCachedResults, plan.generation == app.session?.id, app.session?.state != .stale,
            pendingPlan?.id == plan.id
        else {
            app.error = "This preview no longer belongs to the current evidence; create a new plan"
            return
        }
        let executor = app.executor
        let store = app.store
        let bindings = app.preferences.bindings
        app.perform(
            "Moving to Trash…", usesEvidence: false, mutating: true,
            work: { cancel in
                try Classifier(bindings: bindings).assertDirectTrashAllowed(
                    plan.operations.filter { $0.kind == .trash }.map(\.source), cancellation: cancel)
                let r = try executor.execute(plan, reviewDigest: plan.reviewDigest, cancellation: cancel)
                try store.markStale(generation: plan.generation)
                // The Trash outcome stands even while other journal records are unreadable.
                return (r, try executor.journal().records, try store.sessions())
            },
            completion: { result in
                self.records = result.1
                app.sessions = result.2
                app.session = app.sessions.first { $0.id == plan.generation }
                self.pendingPlan = nil
                app.workspace = .activity
                app.status = "Done. Rescan to update sizes."
            })
    }
    func restore(_ record: ExecutionRecord) {
        let app = app!
        let executor = app.executor
        let store = app.store
        let generation = app.session?.id
        app.perform(
            "Restoring…", usesEvidence: false, mutating: true,
            work: { _ in
                _ = try executor.restore(recordID: record.id)
                if let generation { try store.markStale(generation: generation) }
                return (try executor.records(), try store.sessions())
            },
            completion: {
                self.records = $0.0
                app.sessions = $0.1
                if let generation { app.session = app.sessions.first { $0.id == generation } }
                app.status = "Restored. Rescan to update sizes."
            })
    }
}
