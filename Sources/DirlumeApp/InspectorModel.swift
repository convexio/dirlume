// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import BackupAudit
import Classification
import DirlumeCore
import Foundation
import Observation
import Recommendations

/// Fresh evidence for one selected entry: refreshed metadata, classification and Time Machine exclusion policy.
@MainActor @Observable final class InspectorModel: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    var inspected: FileEntry?
    var classifications: [ClassificationEvidence] = []
    var classificationDiagnostics: [ClassificationDiagnostic] = []
    var policy: PolicyEvidence?
    private(set) var inspectionInProgress = false
    @ObservationIgnored let inspections = LatestTask()

    /// Discards evidence for the inspected entry and any inspection still running.
    func reset() {
        inspections.cancel()
        inspectionInProgress = false
        classifications = []
        classificationDiagnostics = []
        policy = nil
    }

    func inspect(_ entry: FileEntry?) async {
        reset()
        guard let entry, let session = app.session, entry.generation == session.id else {
            inspected = nil
            return
        }
        inspected = entry
        inspectionInProgress = true
        let generation = session.id
        let bindings = app.preferences.bindings
        await inspections.run(
            detached: {
                var detailed = entry
                if entry.token == nil || (try? Metadata.token(entry.path)) != entry.token {
                    detailed.error = "Item changed or is unavailable since the scan; rescan to refresh its evidence"
                } else if entry.metadataDetailsComplete == false {
                    let fresh = try Metadata.observe(entry.path, depth: entry.depth)
                    if fresh.token == entry.token {
                        detailed.package = fresh.package
                        detailed.cloud = fresh.cloud
                        detailed.volumeUUID = fresh.volumeUUID
                        detailed.filesystem = fresh.filesystem
                        detailed.metadataDetailsComplete = true
                        detailed.error = fresh.error
                    } else {
                        detailed.error = "Item changed since the scan; rescan to refresh its evidence"
                    }
                }
                // Inspection refreshes context; a parent manifest can change without
                // changing the selected directory's own token.
                let assessment = try Classifier(bindings: bindings).inspect(detailed)
                let p = TimeMachineAudit.policy(entry.path)
                return (assessment.classifications, p, detailed, assessment.diagnostics)
            },
            publish: { result in
                self.inspectionInProgress = false
                switch result {
                case .success(let value):
                    guard self.inspected?.id == entry.id, self.app.session?.id == generation else { return }
                    self.inspected = value.2
                    self.classifications = value.0
                    self.classificationDiagnostics = value.3
                    self.policy = value.1
                case .failure(let error): self.app.error = error.localizedDescription
                }
            }
        ).value
    }

    var backupPolicyLabel: String {
        switch policy?.state {
        case .eligible: "Included by Time Machine"
        case .excluded: "Excluded from Time Machine"
        case .outsideScope: "Outside backup scope"
        default: "Time Machine status unknown"
        }
    }
    /// The Spotlight suggestion for the inspected folder, once its evidence and the scan totals are final.
    var spotlightFinding: Recommendation? {
        guard let inspected, !inspectionInProgress, app.totalsFinalized, app.session?.state == .completed else {
            return nil
        }
        return RecommendationEngine.findings(entry: inspected, classifications: classifications)
            .first(where: \.isSpotlightReview)
    }
}
