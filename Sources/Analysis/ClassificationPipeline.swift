// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import DirlumeCore
import FilesystemIndex
import Foundation
import Recommendations

/// The one walk → classify → batch-save loop shared by the app and CLI.
///
/// Only `Classifier.isCandidate` paths are loaded and re-observed; every other directory receives an
/// explicit empty result so rows from an earlier interpretation are replaced. A candidate whose
/// metadata changed since the scan is stale and stays unclassified.
public struct ClassificationPipeline {
    public struct Counters: Codable, Sendable {
        public var matches = 0
        public var locations = 0
        public var staleLocations = 0
        public var candidateLocations = 0
        public var skippedLocations = 0
    }
    /// Stage costs in seconds; `callbackSeconds` is time spent in the caller's per-entry handler.
    public struct Profile: Sendable {
        public var metadataSeconds = 0.0
        public var ruleSeconds = 0.0
        public var persistenceSeconds = 0.0
        public var callbackSeconds = 0.0
    }
    /// Also derive and store findings for every directory under `kind`.
    public struct Findings: Sendable {
        public var kind: String
        public var protectedRoots: [FilePath]
        public init(kind: String, protectedRoots: [FilePath] = []) {
            self.kind = kind
            self.protectedRoots = protectedRoots
        }
    }
    public struct Outcome: Sendable {
        public var counters = Counters()
        public var profile = Profile()
    }
    public static let batchSize = 256

    public var store: IndexStore
    public var session: ScanSession
    public var classifier: Classifier
    public var classificationKind: String
    public var findings: Findings?
    public init(
        store: IndexStore, session: ScanSession, classifier: Classifier, classificationKind: String,
        findings: Findings? = nil
    ) {
        self.store = store
        self.session = session
        self.classifier = classifier
        self.classificationKind = classificationKind
        self.findings = findings
    }

    /// Spotlight review needs complete, finalized totals; other findings do not.
    private var spotlightAllowed: Bool {
        session.state == .completed && session.statistics?.totalsFinalized != false
    }

    public func run(
        cancellation: Cancellation = Cancellation(), progress: ((Counters) -> Void)? = nil,
        onEntry: ((FileEntry, [ClassificationEvidence], [Recommendation]) throws -> Void)? = nil
    ) throws -> Outcome {
        var outcome = Outcome()
        var classes: [(Int64, String, [ClassificationEvidence])] = []
        var findingRows: [(Int64, String, [Recommendation])] = []
        func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
        func flush() throws {
            let started = now()
            try store.saveAnalyses(generation: session.id, kind: classificationKind, values: classes)
            if let findings {
                try store.saveAnalyses(generation: session.id, kind: findings.kind, values: findingRows)
            }
            outcome.profile.persistenceSeconds += now() - started
            classes.removeAll(keepingCapacity: true)
            findingRows.removeAll(keepingCapacity: true)
            progress?(outcome.counters)
        }
        try store.walk(
            generation: session.id, kind: .directory, cancellation: cancellation,
            includingPaths: classifier.isCandidate,
            skipped: { id in
                outcome.counters.skippedLocations += 1
                classes.append((id, "unknown", []))
                findingRows.append((id, "none", []))
                if classes.count == Self.batchSize { try flush() }
            }
        ) { entry in
            outcome.counters.candidateLocations += 1
            let metadataStarted = now()
            let current = entry.token != nil && (try? Metadata.token(entry.path)) == entry.token
            outcome.profile.metadataSeconds += now() - metadataStarted
            let rulesStarted = now()
            let evidence = current ? classifier.classify(entry) : []
            outcome.profile.ruleSeconds += now() - rulesStarted
            if !current { outcome.counters.staleLocations += 1 }
            classes.append((entry.id, evidence.first?.family ?? "unknown", evidence))
            var recommendations: [Recommendation] = []
            if let findings {
                recommendations = RecommendationEngine.findings(
                    entry: entry, classifications: evidence, protectedRoots: findings.protectedRoots
                ).filter { $0.kind != .spotlightExclusionReview || spotlightAllowed }
                findingRows.append((entry.id, recommendations.isEmpty ? "none" : "review", recommendations))
            }
            outcome.counters.matches += evidence.count
            if !evidence.isEmpty { outcome.counters.locations += 1 }
            if let onEntry {
                let callbackStarted = now()
                try onEntry(entry, evidence, recommendations)
                outcome.profile.callbackSeconds += now() - callbackStarted
            }
            if classes.count == Self.batchSize { try flush() }
        }
        try flush()
        return outcome
    }
}
