// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import SwiftUI

struct ScanIssuesView: View {
    var session: ScanSession?
    var issues: [FileEntry]
    @Environment(\.dismiss) private var dismiss
    @State private var timingsExpanded: Bool
    init(session: ScanSession?, issues: [FileEntry], expandTiming: Bool = false) {
        self.session = session
        self.issues = issues
        _timingsExpanded = State(initialValue: expandTiming)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Scan Details").font(.title3.bold())
                if let scan = session {
                    Text(summary(scan)).foregroundStyle(.secondary)
                }
            }
            if issues.isEmpty {
                Label("Every item was read.", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            } else {
                Text(
                    "Files can change while a scan runs. The items below couldn’t be fully read, so their sizes may be incomplete."
                ).fixedSize(horizontal: false, vertical: true)
                List(issues) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PathPresentation.abbreviated(entry.path)).lineLimit(1).truncationMode(.middle)
                                .help(entry.path.display).textSelection(.enabled)
                            Text(entry.error ?? "Incomplete").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 2)
                }
                .listStyle(.bordered)
                .frame(minHeight: 80, idealHeight: min(320, CGFloat(issues.count) * 44 + 12))
                if issues.count >= 200 {
                    Text("Showing the first 200.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let note = session?.recoveryNote {
                Label(note, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if let scan = session, let performance = scan.performance {
                DisclosureGroup("Timing", isExpanded: $timingsExpanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            "Reading: \(performance.enumerationSeconds, specifier: "%.2f") s · totals: \(performance.aggregationSeconds, specifier: "%.2f") s · indexes: \(performance.indexSeconds, specifier: "%.2f") s · saving: \(performance.persistenceSeconds, specifier: "%.2f") s"
                        )
                        Text(
                            "\(performance.checkpointCount) progress saves · \(performance.checkpointSeconds, specifier: "%.2f") s · \(ByteCountFormatter.string(fromByteCount: Int64(clamping: performance.checkpointBytes), countStyle: .file)) written"
                        )
                        Text("Progress is saved about once a minute so an interrupted scan can resume.")
                        if let stats = scan.statistics, stats.filesystemBoundaries > 0 {
                            Text("\(stats.filesystemBoundaries.formatted()) other volumes were skipped.")
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 620).fixedSize(horizontal: false, vertical: true)
    }
    private func summary(_ scan: ScanSession) -> String {
        var parts = ["\(scan.entries.formatted()) items"]
        if scan.errors > 0 { parts.append("\(scan.errors.formatted()) couldn’t be read") }
        parts.append(scan.started.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }
}
