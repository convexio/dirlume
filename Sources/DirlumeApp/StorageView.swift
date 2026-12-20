// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import FilesystemIndex
import SwiftUI

/// Saved scans: open, keep or delete them. Retention lives in Settings and applies automatically.
struct StorageView: View {
    @Bindable var model: AppModel
    private var storage: StorageModel { model.storage }
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Saved Scans").font(.title2.bold())
                if let info = storage.info {
                    Text("\(info.generations.count) scan\(info.generations.count == 1 ? "" : "s") · \(size(info.totalBytes)) used")
                        .foregroundStyle(.secondary)
                        .help("Scan data \(size(info.snapshotBytes)) · index \(size(info.catalogBytes))")
                }
            }.padding([.horizontal, .top], 20).padding(.bottom, 12)
            if let info = storage.info {
                List(info.generations) { scan in
                    row(scan)
                }
                .listStyle(.inset)
                .frame(minHeight: 120, idealHeight: min(420, CGFloat(info.generations.count) * 58 + 20))
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
            Divider()
            HStack {
                Text("Older scans are removed automatically. Change how many to keep in Settings.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.working { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(16)
        }
        .frame(width: 640).fixedSize(horizontal: false, vertical: true)
        .task { storage.refresh() }
    }
    private func row(_ scan: GenerationStorage) -> some View {
        HStack(spacing: 12) {
            Image(systemName: scan.pinned ? "pin.fill" : "clock").foregroundStyle(scan.pinned ? .orange : .secondary)
                .frame(width: 18).accessibilityLabel(scan.pinned ? "Kept" : "")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(scan.session.roots.map { PathPresentation.abbreviated($0) }.joined(separator: ", "))
                        .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if model.session?.id == scan.id {
                        Text("Open").font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text(
                    scan.session.started.formatted(date: .abbreviated, time: .shortened) + " · " + size(scan.snapshotBytes)
                        + (scan.session.state == .completed ? "" : " · " + stateLabel(scan.session.state))
                ).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open") {
                model.openSession(scan.session)
                dismiss()
            }.disabled(model.session?.id == scan.id)
            Toggle("Keep", isOn: Binding(get: { scan.pinned }, set: { storage.setPinned(scan, pinned: $0) }))
                .toggleStyle(.button).help("Keep this scan when older scans are removed")
            Button(role: .destructive) {
                storage.removeScan(scan.id)
            } label: {
                Image(systemName: "trash")
            }
            .help(storage.isDeletable(scan) ? "Delete this scan" : "This scan is in use and can’t be deleted")
            .accessibilityLabel("Delete scan")
            .disabled(!storage.isDeletable(scan))
        }
        .controlSize(.small)
        .disabled(model.working || model.scanner.scanning).padding(.vertical, 4)
    }
    private func stateLabel(_ state: ScanState) -> String {
        switch state {
        case .completed: "Complete"
        case .stale: "Outdated"
        case .cancelled: "Cancelled"
        case .running: "In progress"
        case .interrupted: "Interrupted"
        case .failed: "Failed"
        }
    }
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
