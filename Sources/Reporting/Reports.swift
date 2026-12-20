// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import Classification
import CryptoKit
import DirlumeCore
import Foundation
import Recommendations

public struct ReportItem: Codable, Sendable {
    public var path: String
    public var kind: EntryKind
    public var logicalBytes: Int64?
    public var allocatedBytes: Int64?
    public var dataForkBytes: Int64?
    public var measurementSource: String?
    public var uniqueLogicalTotal: Int64
    public var uniqueAllocatedTotal: Int64
    public var unknownDescendants: Int64
    public var ownerContribution: Bool
    public var observedAt: Date
    public var error: String?
    public var scanSkipReason: ScanSkipReason?
    public var classifications: [ClassificationEvidence]
    public var policy: PolicyEvidence?
    public var recommendations: [Recommendation]
    public var spotlight: SpotlightEvidence?
}
public struct Report: Codable, Sendable {
    public var schemaVersion = 1
    public var versions = Versions.current
    public var generated = Date()
    public var generation: Int64
    public var scanState: ScanState
    public var totalsFinalized: Bool?
    public var scanStatistics: ScanStatistics?
    public var collectionStarted: Date
    public var collectionFinished: Date?
    public var roots: [String]
    public var pathRedacted: Bool
    public var selectionComplete: Bool
    public var selectedEntryCount: Int
    public var items: [ReportItem]
    public var limitations = [
        "Total-file and data-fork measures differ. Unknown values are not zero.",
        "Unique-object totals attribute hard links once. Allocation is not guaranteed reclaimable storage.",
        "Time Machine exclusion policy is separate from completed backup presence.",
    ]
}
public struct ReportBuilder: Sendable {
    private let salt: Data
    public var redact: Bool
    public init(redact: Bool) {
        self.redact = redact
        salt = Data(UUID().uuidString.utf8)
    }
    public func path(_ path: FilePath) -> String {
        if !redact { return path.display }
        return "[path-" + SHA256.hash(data: salt + path.bytes).prefix(6).map { String(format: "%02x", $0) }.joined()
            + "]"
    }
    public func text(_ text: String) -> String {
        guard redact else { return text }
        // Evidence prose may contain paths outside the exported entry set. Remove the
        // entire path-bearing suffix rather than risk partial redaction of spaces.
        return text.replacingOccurrences(of: #"/(?:[^\n;]+)"#, with: "[redacted path]", options: .regularExpression)
    }
    public func item(
        _ entry: FileEntry, classifications: [ClassificationEvidence] = [], policy: PolicyEvidence? = nil,
        recommendations: [Recommendation] = [], spotlight: SpotlightEvidence? = nil
    ) -> ReportItem {
        let classes = classifications.map { c in
            var c = c
            c.evidence = c.evidence.map(text)
            c.risk = text(c.risk)
            return c
        }
        var p = policy
        p?.reason = policy.map { text($0.reason) } ?? ""
        // Recommendation paths contain raw bytes; exclude those from report DTOs.
        return ReportItem(
            path: path(entry.path), kind: entry.kind, logicalBytes: entry.logical, allocatedBytes: entry.allocated,
            dataForkBytes: entry.dataFork, measurementSource: entry.measurementSource,
            uniqueLogicalTotal: entry.logicalTotal, uniqueAllocatedTotal: entry.allocatedTotal,
            unknownDescendants: entry.unknownCount, ownerContribution: entry.ownsObject, observedAt: entry.observedAt,
            error: entry.error.map(text), scanSkipReason: entry.scanSkipReason, classifications: classes, policy: p,
            recommendations: recommendations.map { r in
                var r = r
                r.spotlight?.reference = nil
                if redact { r.path = FilePath(bytes: Data(path(r.path).utf8)) }
                r.explanation = text(r.explanation)
                r.risk = text(r.risk)
                r.consequences = text(r.consequences)
                return r
            }, spotlight: spotlight)
    }
    public func report(session: ScanSession, items: [ReportItem], selectionComplete: Bool) -> Report {
        var report = Report(
            generation: session.id, scanState: session.state,
            totalsFinalized: session.statistics?.totalsFinalized ?? (session.state == .completed),
            scanStatistics: session.statistics, collectionStarted: session.started,
            collectionFinished: session.finished, roots: session.roots.map(path), pathRedacted: redact,
            selectionComplete: selectionComplete, selectedEntryCount: items.count, items: items)
        if report.totalsFinalized == false {
            report.limitations.append(
                "Totals are provisional: hard links and directory totals were not finalized. Directory aggregate fields are pending, not measured zero."
            )
        }
        return report
    }
    /// Whole report as Markdown: the same header and item sections `ReportStream` writes.
    public static func markdown(_ report: Report) -> String {
        MarkdownReport.header(report)
            + report.items.map { MarkdownReport.section($0, totalsFinalized: report.totalsFinalized != false) }.joined()
    }
}

/// The single Markdown renderer for complete and streamed reports.
enum MarkdownReport {
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "<", with: "&lt;")
    }
    static func header(_ report: Report) -> String {
        let lines =
            [
                "# Dirlume report", "", "Generated: \(report.generated.formatted(.iso8601))",
                "Generation: \(report.generation) · \(report.scanState.rawValue)",
                "Paths redacted: \(report.pathRedacted)", "Totals finalized: \(report.totalsFinalized == true)",
                "Export selection complete: \(report.selectionComplete)", "", "Evidence and limitations:",
            ] + report.limitations.map { "- " + $0 } + ["", "All selected entries follow."]
        return lines.joined(separator: "\n") + "\n"
    }
    static func section(_ item: ReportItem, totalsFinalized: Bool) -> String {
        let measure = totalsFinalized ? "Unique" : "Provisional"
        var lines = [
            "", "### " + escape(item.path), "",
            "- \(measure) logical bytes: \(item.uniqueLogicalTotal)",
            "- \(measure) allocated bytes: \(item.uniqueAllocatedTotal)",
            "- Data-fork bytes: \(item.dataForkBytes.map(String.init) ?? "unknown")",
            "- Unresolved descendants: \(item.unknownDescendants)",
            "- Observed: \(item.observedAt.formatted(.iso8601))",
        ]
        if let source = item.measurementSource { lines.append("- Measurement source: " + escape(source)) }
        if let error = item.error {
            lines.append((item.scanSkipReason == nil ? "- Collection error: " : "- Skipped: ") + escape(error))
        }
        for c in item.classifications {
            lines.append(
                "- \(c.id) v\(c.ruleVersion), pack \(c.packVersion): \(c.category.rawValue), \(c.confidence.rawValue) owner confidence. Regeneration: \(escape(c.regeneration)). Review required."
            )
            lines += c.evidence.map { "  - " + escape($0) }
        }
        if let p = item.policy {
            lines.append(
                "- Current policy: \(p.state.rawValue) · \(p.adapter) · \(p.collected.formatted(.iso8601)). \(escape(p.reason))"
            )
        }
        if let spotlight = item.spotlight {
            lines.append("- Spotlight exclusion: " + spotlight.status.rawValue + ". " + escape(spotlight.reason))
            if let decision = spotlight.decision { lines.append("- Spotlight user choice: " + decision.title) }
            if let date = spotlight.recordedAt { lines.append("- Spotlight review recorded: " + date.formatted(.iso8601)) }
        }
        for r in item.recommendations {
            lines.append(
                "- Finding: \(escape(r.explanation)) Risk: \(escape(r.risk)). Consequences: \(escape(r.consequences))")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Atomic streaming export keeps million-entry reports independent of UI memory.
public final class ReportStream {
    private let handle: FileHandle
    private let temporary: URL
    private let destination: URL
    private let markdown: Bool
    private let totalsFinalized: Bool
    private var first = true
    private var finished = false
    public private(set) var count = 0
    public init(destination: URL, session: ScanSession, builder: ReportBuilder, markdown: Bool) throws {
        self.destination = destination
        self.markdown = markdown
        totalsFinalized = session.statistics?.totalsFinalized ?? (session.state == .completed)
        temporary = destination.deletingLastPathComponent().appendingPathComponent(
            ".dirlume-export-" + UUID().uuidString)
        guard
            FileManager.default.createFile(
                atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw DirlumeError.message("Cannot create export temporary file") }
        handle = try FileHandle(forWritingTo: temporary)
        let report = builder.report(session: session, items: [], selectionComplete: true)
        if markdown {
            try handle.write(contentsOf: Data(MarkdownReport.header(report).utf8))
        } else {
            var header = try JSONSerialization.jsonObject(with: Codec.encoder().encode(report)) as! [String: Any]
            header.removeValue(forKey: "items")
            header["selectedEntryCount"] = session.entries
            var data = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
            data.removeLast()
            data.append(Data(",\"items\":[\n".utf8))
            try handle.write(contentsOf: data)
        }
    }
    deinit {
        try? handle.close()
        if !finished { try? FileManager.default.removeItem(at: temporary) }
    }
    public func append(_ item: ReportItem) throws {
        if markdown {
            try handle.write(contentsOf: Data(MarkdownReport.section(item, totalsFinalized: totalsFinalized).utf8))
        } else {
            if !first { try handle.write(contentsOf: Data(",\n".utf8)) }
            try handle.write(contentsOf: Codec.encoder().encode(item))
        }
        count += 1
        first = false
    }
    public func finish() throws {
        guard !finished else { return }
        if !markdown { try handle.write(contentsOf: Data("\n]}\n".utf8)) }
        try handle.synchronize()
        try handle.close()
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        finished = true
    }
}
