// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import Analysis
import BackupAudit
import Classification
import DirlumeCore
import FilesystemIndex
import Recommendations
import Reporting

extension AppModel {
    /// Streams a report of the current generation with every stored evidence kind for each entry.
    func export(markdown: Bool, redact: Bool) {
        guard let session else { return }
        let store = store
        let preferences = preferences
        let spotlightReviews = Dictionary(
            suggestions.spotlightHistory.reviews.map { ($0.path, $0) }, uniquingKeysWith: { _, latest in latest })
        let boot = currentBootSession
        let panel = NSSavePanel()
        panel.nameFieldStringValue = markdown ? "Dirlume-report.md" : "Dirlume-report.json"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        var export = ReportExport(classificationKind: preferences.classificationKind)
        export.recommendationKinds = [preferences.recommendationKind]
        export.spotlight = { e, recommendations in
            let review = spotlightReviews[e.path]
            guard e.kind == .directory, review != nil || recommendations.contains(where: \.isSpotlightReview) else {
                return nil
            }
            let reference = e.error == nil
                ? e.token.flatMap { token in
                    e.volumeUUID.map { SpotlightReference(token: token, volumeUUID: $0, bootSession: boot) }
                } : nil
            return SpotlightEvidence.assess(path: e.path, reference: reference, review: review, currentBoot: boot)
        }
        let request = export
        perform(
            "Exporting report…",
            work: { cancel in
                try request.write(
                    store: store, session: session, destination: destination, markdown: markdown, redact: redact,
                    cancellation: cancel)
            }, completion: { self.status = "Exported \($0.formatted()) items." })
    }
}
