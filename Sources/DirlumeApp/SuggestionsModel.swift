// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import Analysis
import Classification
import DirlumeCore
import Foundation
import Observation
import Recommendations

/// Findings from classification, the Spotlight review history and the Spotlight/Homebrew review sheets.
@MainActor @Observable final class SuggestionsModel: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    var findings: [Recommendation] = []
    /// Scan-time size and plain title for each entry that produced a finding, keyed by entry ID.
    var details: [Int64: FindingDetail] = [:]
    var spotlightHistory = SpotlightReviewHistory()
    var spotlightHistoryError: String?
    var pendingSpotlightReview: SpotlightReviewContext?
    var pendingHomebrewReview: HomebrewReviewContext?

    private var historyURL: URL { app.support.appendingPathComponent("spotlight-reviews.json") }

    func loadHistory() {
        guard FileManager.default.fileExists(atPath: historyURL.path) else { return }
        do {
            spotlightHistory = try Codec.decoder().decode(
                SpotlightReviewHistory.self, from: BoundedRead.data(FilePath(historyURL), limit: 8 * 1024 * 1024))
        } catch { spotlightHistoryError = error.localizedDescription }
    }
    func resetEvidence() {
        findings = []
        details = [:]
        pendingSpotlightReview = nil
        pendingHomebrewReview = nil
    }

    // MARK: Classification

    func classifyAll() {
        let app = app!
        guard let session = app.session else { return }
        let store = app.store
        let bindings = app.preferences.bindings
        let protected = app.preferences.protectedRoots
        let classificationKind = app.preferences.classificationKind
        let recommendationKind = app.preferences.recommendationKind
        app.perform(
            "Looking for caches and build files…",
            work: { cancel in
                let pipeline = ClassificationPipeline(
                    store: store, session: session, classifier: try Classifier(bindings: bindings),
                    classificationKind: classificationKind,
                    findings: .init(kind: recommendationKind, protectedRoots: protected))
                var findings: [Recommendation] = []
                var details: [Int64: FindingDetail] = [:]
                _ = try pipeline.run(
                    cancellation: cancel,
                    onEntry: { e, classes, recommendations in
                        guard findings.count < 10000, !recommendations.isEmpty else { return }
                        findings += recommendations.prefix(10000 - findings.count)
                        let recognized = classes.first(where: \.isCleanupCandidate) ?? classes.first
                        details[e.id] = FindingDetail(
                            allocated: e.allocatedTotal, files: e.fileCount, title: recognized?.friendlyTitle,
                            summary: recognized.map { FindingDetail.firstSentence($0.friendlyRegeneration) })
                    })
                return (details, findings)
            },
            completion: { details, findings in
                self.findings = findings
                self.details = details
                app.tasks.track { await app.reloadEvidence() }
            })
    }

    // MARK: Summary

    /// Findings that can go through the reviewed Trash flow, largest first.
    var cleanupFindings: [Recommendation] {
        findings.filter(\.isCleanupCandidate).sorted {
            let left = details[$0.entryID]?.allocated ?? 0
            let right = details[$1.entryID]?.allocated ?? 0
            return left == right ? $0.path < $1.path : left > right
        }
    }
    /// Tool-managed caches, largest first; cleared with the owning tool's command, never by Trash.
    var toolFindings: [Recommendation] {
        findings.filter(\.isToolMaintenance).sorted {
            (details[$0.entryID]?.allocated ?? 0) > (details[$1.entryID]?.allocated ?? 0)
        }
    }
    /// Scan-time allocated bytes of the given findings, counting nested locations once.
    func estimatedBytes(_ items: [Recommendation]) -> Int64 {
        let sorted = items.sorted { $0.path.bytes.count < $1.path.bytes.count }
        var counted: [FilePath] = []
        var total: Int64 = 0
        for item in sorted where !counted.contains(where: { $0.contains(item.path) }) {
            counted.append(item.path)
            total += details[item.entryID]?.allocated ?? 0
        }
        return total
    }
    /// Badge for an explorer row: cleanup candidates first, then tool-managed caches.
    func badge(for entryID: Int64) -> FindingBadge? {
        guard details[entryID] != nil else { return nil }
        let own = findings.filter { $0.entryID == entryID }
        if own.contains(where: \.isCleanupCandidate) { return .cleanup }
        if own.contains(where: \.isToolMaintenance) { return .toolMaintenance }
        return nil
    }
    /// Opens the reviewed Trash flow for the given cleanup findings; the review sheet remains the gate.
    func reviewCleanup(_ items: [Recommendation]) {
        let app = app!
        do {
            let entries = try items.compactMap { try app.store.entry($0.entryID) }
                .filter { $0.generation == app.session?.id }
            guard !entries.isEmpty else { return }
            app.activity.planTrash(entries)
        } catch { app.error = error.localizedDescription }
    }

    // MARK: Spotlight

    func spotlightFindings(includeReviewed: Bool = false) -> [Recommendation] {
        findings.filter { $0.isSpotlightReview && (includeReviewed || spotlightEvidence($0).decision == nil) }
            .sorted {
                let left = $0.spotlight?.observedFiles ?? 0
                let right = $1.spotlight?.observedFiles ?? 0
                return left == right ? $0.path < $1.path : left > right
            }
    }
    func spotlightEvidence(_ finding: Recommendation) -> SpotlightEvidence {
        SpotlightEvidence.assess(
            path: finding.path, reference: finding.spotlight?.reference,
            review: spotlightHistory.reviews.first { $0.path == finding.path }, currentBoot: app.currentBootSession)
    }
    func reviewSpotlight(_ finding: Recommendation) {
        let app = app!
        guard !app.usingCachedResults, finding.isSpotlightReview, let session = app.session,
            session.state == .completed, app.totalsFinalized
        else { return }
        let store = app.store
        let bindings = app.preferences.bindings
        app.perform(
            "Checking folder…",
            work: { cancel in
                try cancel.check()
                guard let entry = try store.entry(finding.entryID), entry.generation == session.id,
                    entry.path == finding.path
                else {
                    throw DirlumeError.message(
                        "This suggestion belongs to another generation; analyze the current scan")
                }
                let fresh = try SpotlightSuggestions.prepare(entry: entry)
                let classes = try Classifier(bindings: bindings).classify(fresh)
                guard
                    let candidate = RecommendationEngine.findings(entry: fresh, classifications: classes)
                        .first(where: \.isSpotlightReview)
                else {
                    throw DirlumeError.message(
                        "The folder no longer meets the Spotlight suggestion criteria; rescan and analyze again")
                }
                try cancel.check()
                return SpotlightReviewContext(entry: fresh, finding: candidate)
            }, completion: { self.pendingSpotlightReview = $0 })
    }
    func openSpotlightSettings() {
        let workspace = NSWorkspace.shared
        if !workspace.open(SpotlightSuggestions.settingsURL),
            !workspace.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        {
            app.error =
                "Open System Settings, choose Spotlight, then Search Privacy. Copy or drag the reviewed folder into the list."
        }
        app.status =
            "In System Settings, open Spotlight → Search Privacy and add the folder."
    }
    private func saveSpotlightHistory(_ history: SpotlightReviewHistory) throws {
        guard spotlightHistoryError == nil else {
            throw DirlumeError.message(
                "Saved Spotlight reviews are unreadable; repair the review history before saving another decision")
        }
        let bytes = try Codec.encoder().encode(history)
        guard history.reviews.count <= 10000, bytes.count <= 8 * 1024 * 1024 else {
            throw DirlumeError.message("Spotlight review history is full; remove older decisions before adding another")
        }
        try bytes.write(to: historyURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyURL.path)
        spotlightHistory = history
    }
    func recordSpotlight(_ context: SpotlightReviewContext, decision: SpotlightReviewDecision) {
        let app = app!
        guard !app.usingCachedResults, pendingSpotlightReview?.id == context.id,
            context.entry.generation == app.session?.id
        else { return }
        let boot = app.currentBootSession
        app.perform(
            "Saving…",
            work: { cancel in
                try cancel.check()
                let review = try SpotlightReview(
                    entry: SpotlightSuggestions.prepare(entry: context.entry), decision: decision, bootSession: boot)
                try cancel.check()
                return review
            },
            completion: { review in
                do {
                    var history = self.spotlightHistory
                    history.reviews.removeAll { $0.path == review.path }
                    history.reviews.append(review)
                    try self.saveSpotlightHistory(history)
                    self.pendingSpotlightReview = nil
                    app.status = "Spotlight choice saved."
                } catch { app.error = error.localizedDescription }
            })
    }
    func resetSpotlight(_ path: FilePath) {
        do {
            var history = spotlightHistory
            history.reviews.removeAll { $0.path == path }
            try saveSpotlightHistory(history)
        } catch { app.error = error.localizedDescription }
    }

    // MARK: Homebrew

    func reviewHomebrew(_ entry: FileEntry) {
        let app = app!
        guard !app.usingCachedResults, !app.scanner.scanning, !app.working, entry.generation == app.session?.id
        else { return }
        let bindings = app.preferences.bindings
        app.perform(
            "Checking Homebrew cache…",
            work: { _ in
                let fresh = try Metadata.observe(entry.path)
                guard fresh.token == entry.token,
                    try Classifier(bindings: bindings).classify(fresh).contains(where: \.isHomebrewDownloads)
                else {
                    throw DirlumeError.message("Homebrew cache evidence changed. Refresh disk usage before reviewing.")
                }
                return HomebrewReviewContext(entry: entry)
            }, completion: { self.pendingHomebrewReview = $0 })
    }
    func reviewHomebrew(_ finding: Recommendation) {
        do {
            guard finding.isHomebrewDownloads, let session = app.session,
                let entry = try app.store.entry(path: finding.path, generation: session.id), entry.id == finding.entryID
            else { return }
            reviewHomebrew(entry)
        } catch { app.error = error.localizedDescription }
    }
}

struct FindingDetail: Sendable {
    var allocated: Int64
    var files: Int64
    var title: String?
    var summary: String?
    static func firstSentence(_ text: String) -> String {
        guard let end = text.firstIndex(of: ".") else { return text }
        return String(text[...end])
    }
}
enum FindingBadge { case cleanup, toolMaintenance }
