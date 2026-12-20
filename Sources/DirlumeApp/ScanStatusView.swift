// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import DirlumeCore
import FilesystemIndex
import SwiftUI

struct ScanStatusView: View {
    let progress: ScanProgress?
    let cancel: () -> Void
    @State private var showWorkers = false
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                ProgressView().controlSize(.small)
                Text(progress?.detail ?? "Starting scan…").fontWeight(.medium).lineLimit(1)
                Spacer()
                Button("Cancel", action: cancel).controlSize(.small)
            }
            if let progress {
                let totals = progress.session.statistics ?? ScanStatistics()
                HStack(spacing: 12) {
                    counts(totals)
                    foundSize(totals)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let elapsed =
                            progress.elapsed
                            + (progress.phase == .finished
                                ? 0 : max(0, ProcessInfo.processInfo.systemUptime - progress.observedUptime))
                        Text("\(Int(elapsed) / 60)m \(Int(elapsed) % 60)s")
                    }
                    if progress.phase == .scanning && progress.itemsPerSecond > 0 {
                        Text("\(Int(progress.itemsPerSecond).formatted()) items/s")
                            .help("\(progress.workers) threads")
                    }
                }.foregroundStyle(.secondary).monospacedDigit().accessibilityElement(children: .combine)
                let notes = collectionNotes(progress)
                if !notes.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).accessibilityHidden(true)
                        Text(notes.joined(separator: " · "))
                    }.monospacedDigit()
                }
                if progress.phase == .scanning {
                    HStack(spacing: 8) {
                        Text(PathPresentation.abbreviated(progress.current))
                            .lineLimit(1).truncationMode(.middle)
                            .help(progress.current.display).textSelection(.enabled)
                            .accessibilityLabel("Current folder: " + progress.current.display)
                            .contextMenu {
                                Button("Copy Path") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(progress.current.display, forType: .string)
                                }
                            }
                        Spacer(minLength: 0)
                        Button(showWorkers ? "Hide Folders" : "Show Folders (\(progress.activePaths.count))") {
                            showWorkers.toggle()
                        }
                        .buttonStyle(.borderless)
                    }
                    if showWorkers {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(progress.activePaths, id: \.bytes) { path in
                                    Text(PathPresentation.abbreviated(path)).lineLimit(1).truncationMode(.middle)
                                        .help(path.display).accessibilityLabel(path.display)
                                }.foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 100)
                    }
                }
            }
        }.font(.caption).padding(12)
    }
    private func counts(_ totals: ScanStatistics) -> some View {
        HStack(spacing: 16) {
            Text("\(totals.files.formatted()) files")
            Text("\(totals.directories.formatted()) folders")
            if totals.otherItems > 0 { Text("\(totals.otherItems.formatted()) other items") }
        }
    }
    private func foundSize(_ totals: ScanStatistics) -> some View {
        Text("\(bytes(totals.allocatedBytes)) found so far")
    }
    private func collectionNotes(_ progress: ScanProgress) -> [String] {
        let totals = progress.session.statistics ?? ScanStatistics()
        var notes: [String] = []
        if progress.session.errors > 0 { notes.append("\(progress.session.errors.formatted()) couldn’t be read") }
        if totals.filesystemBoundaries > 0 {
            notes.append("\(totals.filesystemBoundaries.formatted()) other volumes skipped")
        }
        if totals.unmeasuredFiles > 0 { notes.append("\(totals.unmeasuredFiles.formatted()) files of unknown size") }
        if totals.cloudItems > 0 { notes.append("\(totals.cloudItems.formatted()) in iCloud only") }
        return notes
    }
    private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
}
