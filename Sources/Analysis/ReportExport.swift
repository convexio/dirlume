// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import DirlumeCore
import FilesystemIndex
import Foundation
import Recommendations
import Reporting

/// Streams a report of one generation from a consistent read snapshot, shared by the app and CLI.
public struct ReportExport: Sendable {
    public var classificationKind: String
    /// Finding kinds whose stored recommendations are concatenated in this order.
    public var recommendationKinds: [String] = []
    /// Optional Spotlight evidence for an entry, given its stored findings.
    public var spotlight: (@Sendable (FileEntry, [Recommendation]) -> SpotlightEvidence?)?
    public init(classificationKind: String) { self.classificationKind = classificationKind }

    @discardableResult
    public func write(
        store: IndexStore, session: ScanSession, destination: URL, markdown: Bool, redact: Bool,
        cancellation: Cancellation = Cancellation()
    ) throws -> Int {
        guard session.state != .running else {
            throw DirlumeError.message("Wait for or cancel the active scan before exporting a consistent generation")
        }
        let kinds = [classificationKind, AnalysisKind.policy] + recommendationKinds
        return try store.withReadSnapshot { store in
            let builder = ReportBuilder(redact: redact)
            let stream = try ReportStream(
                destination: destination, session: session, builder: builder, markdown: markdown)
            try store.walkWithAnalyses(generation: session.id, kinds: kinds, cancellation: cancellation) { e, stored in
                let classifications =
                    try stored.value([ClassificationEvidence].self, kind: classificationKind) ?? []
                let policy = try stored.value(PolicyEvidence.self, kind: AnalysisKind.policy)
                let recommendations = try recommendationKinds.flatMap {
                    try stored.value([Recommendation].self, kind: $0) ?? []
                }
                try stream.append(
                    builder.item(
                        e, classifications: classifications, policy: policy, recommendations: recommendations,
                        spotlight: spotlight?(e, recommendations)))
            }
            try stream.finish()
            return stream.count
        }
    }
}
