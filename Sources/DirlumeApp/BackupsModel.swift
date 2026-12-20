// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import BackupAudit
import DirlumeCore
import FilesystemIndex
import Foundation
import Observation

/// Time Machine status/policy checks and protected-folder management.
@MainActor @Observable final class BackupsModel: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    var tmStatus: TimeMachineStatus?

    func resetEvidence() {}

    func protect(_ entry: FileEntry) {
        if !app.preferences.protectedRoots.contains(entry.path) {
            app.preferences.protectedRoots.append(entry.path)
            app.persist()
        }
    }

    func auditTimeMachine() {
        let app = app!
        let store = app.store
        let generation = app.session?.id
        let chosen = app.browser.entries
        app.perform(
            "Checking Time Machine…",
            work: { cancel in
                let status = try TimeMachineAudit.status(cancellation: cancel)
                if let generation {
                    for e in chosen {
                        try cancel.check()
                        let p = TimeMachineAudit.policy(e.path)
                        try store.saveAnalysis(
                            generation: generation, entry: e.id, kind: AnalysisKind.policy, label: p.state.rawValue,
                            value: p)
                    }
                }
                return status
            },
            completion: {
                self.tmStatus = $0
                app.status = "Time Machine status updated."
                app.tasks.track {
                    await app.inspectSelection()
                    await app.browser.load()
                }
            })
    }
}
