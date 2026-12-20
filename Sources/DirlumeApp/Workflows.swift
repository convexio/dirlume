// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import AppKit
import BackupAudit
import Classification
import DirlumeCore
import DuplicateAnalysis
import Reporting
import SwiftUI

struct DuplicateView: View {
    var model: AppModel
    @Bindable private var duplicates: DuplicatesModel
    init(model: AppModel) {
        self.model = model
        duplicates = model.duplicates
    }
    var body: some View {
        if let result = duplicates.result {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            result.totalGroups == 0
                                ? "No Duplicates Found"
                                : "\(result.totalGroups.formatted()) \(result.totalGroups == 1 ? "Set" : "Sets") of Duplicates"
                        ).font(.title2.bold())
                        Text("Choose the copy to keep in each set, then review the others.")
                            .foregroundStyle(.secondary)
                            .help("Files are compared by their full contents, including resource forks. Hard links count once.")
                    }
                    Spacer()
                    Button {
                        duplicates.analyze()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.help("Find Duplicates Again").accessibilityLabel("Find duplicates again")
                        .disabled(model.working || model.scanner.scanning)
                }.padding(20)
                if !result.complete {
                    BannerView(
                        text: "Some files couldn’t be compared, so this list may be incomplete.",
                        systemImage: "exclamationmark.triangle.fill"
                    ) { EmptyView() }
                }
                Divider()
                List {
                    ForEach(result.groups) { group in
                        Section {
                            ForEach(group.members) { member in memberRow(group, member) }
                            if group.metadataDiffers {
                                Label(
                                    "These copies differ in permissions, tags or attributes, so they can’t be cleaned up here.",
                                    systemImage: "exclamationmark.triangle.fill"
                                ).foregroundStyle(.orange).font(.caption)
                            }
                            HStack {
                                if group.members.count >= 200 {
                                    Button("Show More Copies") {
                                        if let id = group.members.last?.id {
                                            duplicates.members(groupID: group.id, after: id)
                                        }
                                    }
                                }
                                Spacer()
                                Button("Review Other Copies…") {
                                    guard let id = duplicates.retained[group.id],
                                        let kept = group.members.first(where: { $0.id == id })
                                    else { return }
                                    model.activity.planTrash(
                                        group.members.filter { $0.id != id }.map(\.entry), retained: [kept.entry])
                                }
                                .disabled(
                                    duplicates.retained[group.id] == nil || model.usingCachedResults || model.working
                                        || group.metadataDiffers
                                )
                                .help(
                                    duplicates.retained[group.id] == nil
                                        ? "Choose the copy to keep first" : "Review the other shown copies before moving them to the Trash")
                            }.controlSize(.small)
                        } header: {
                            Text(
                                "\(group.members.count) copies · \(ByteCountFormatter.string(fromByteCount: group.members.first?.entry.logical ?? 0, countStyle: .file)) each"
                            ).help("Content fingerprint " + String(group.id.prefix(16)))
                        }
                    }
                    if result.groups.count >= 100 {
                        HStack {
                            Button("First Sets") { duplicates.nextGroups() }
                            Button("More Sets") {
                                if let id = result.groups.last?.id { duplicates.nextGroups(after: id) }
                            }
                        }
                    }
                    if !result.skipped.isEmpty {
                        Section("Couldn’t Compare") {
                            ForEach(result.skipped, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }.listStyle(.inset)
            }
        } else {
            ContentUnavailableView {
                Label("Find Duplicate Files", systemImage: "doc.on.doc")
            } description: {
                Text("Dirlume compares file contents to find identical copies. Nothing is changed until you review it.")
            } actions: {
                Button("Find Duplicates") { duplicates.analyze() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.working || model.scanner.scanning || model.session == nil)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func memberRow(_ group: DuplicateGroup, _ member: DuplicateMember) -> some View {
        let kept = duplicates.retained[group.id] == member.id
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: member.entry.path.display)).resizable()
                .frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(member.entry.name).lineLimit(1).truncationMode(.middle)
                Text(PathPresentation.abbreviated(member.entry.path.parent)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(member.entry.path.display)
            }
            Spacer()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([member.entry.path.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }.buttonStyle(.borderless).help("Reveal in Finder").accessibilityLabel("Reveal in Finder")
            Toggle("Keep", isOn: Binding(
                get: { kept },
                set: { if $0 { duplicates.retained[group.id] = member.id } else { duplicates.retained[group.id] = nil } }
            )).toggleStyle(.button).controlSize(.small).tint(.green)
                .help("Keep this copy")
        }.padding(.vertical, 2)
    }
}
struct ProtectionView: View {
    @Bindable var model: AppModel
    private var backups: BackupsModel { model.backups }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Backups").font(.title2.bold())
                    Spacer()
                    Button("Check Time Machine") { backups.auditTimeMachine() }.disabled(model.working)
                }
                Text(
                    "Audit Time Machine exclusions and protect important folders from cleanup. macOS backup exclusions are also honored by compatible backup tools such as Seponio (restic --exclude-macos-backup)."
                )
                .foregroundStyle(.secondary)
                GroupBox("Time Machine") {
                    VStack(alignment: .leading, spacing: 8) {
                        if let status = backups.tmStatus {
                            ForEach(status.destinations, id: \.self) { Text($0) }
                            Text("History: " + status.historyState.rawValue)
                            Text(status.history).textSelection(.enabled)
                        } else {
                            Text("Choose Check Time Machine to read configured destinations, latest backup status and exclusions for the current folder.")
                                .foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Important Folders") {
                    VStack(alignment: .leading, spacing: 12) {
                        if model.preferences.protectedRoots.isEmpty {
                            Text(
                                "Select a folder in Disk Usage and choose Mark as Important. Important folders are never suggested for cleanup and cannot be added to a Trash plan."
                            )
                        }
                        ForEach(model.preferences.protectedRoots) { root in
                            HStack {
                                Text(root.display).font(.callout).textSelection(.enabled)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    model.preferences.protectedRoots.removeAll { $0 == root }
                                    model.persist()
                                }
                            }.padding(.vertical, 2)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                CacheBindingsView(model: model)
            }.padding(24)
        }
    }
}
struct CacheBindingsView: View {
    @Bindable var model: AppModel
    @State private var family = "javascript"
    @State private var ruleID = ""
    @State private var producerVersion = ""
    @State private var provenance = ""
    var body: some View {
        GroupBox("Explicit tool and application cache locations") {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    "Choose the exact cache role and bind its directory, including custom locations. Ownership, producer-version evidence and regeneration remain separate review questions."
                ).font(.caption)
                HStack {
                    Picker("Owner", selection: $family) {
                        ForEach(
                            [
                                "javascript", "rust", "python", "swift", "xcode", "go", "gradle", "maven", "dotnet",
                                "chrome", "chromium", "intellij", "homebrew", "uv", "playwright",
                            ], id: \.self
                        ) { Text($0).tag($0) }
                    }.frame(width: 180)
                    Picker("Cache role", selection: $ruleID) {
                        Text("Legacy parent layout").tag("")
                        ForEach(
                            ((try? Classifier().rules) ?? []).filter { $0.scope != .project && $0.family == family },
                            id: \.id
                        ) { Text($0.id).tag($0.id) }
                    }
                    TextField("Producer version", text: $producerVersion).frame(width: 100)
                    TextField("Location/producer provenance", text: $provenance)
                    Button("Bind cache directory…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK, let url = panel.url {
                            model.preferences.bindings.append(
                                CacheBinding(
                                    root: FilePath(url), family: family, provenance: provenance,
                                    ruleID: ruleID.isEmpty ? nil : ruleID,
                                    producerVersion: producerVersion.isEmpty ? nil : producerVersion))
                            model.persist()
                        }
                    }.disabled(provenance.isEmpty)
                }
                ForEach(model.preferences.bindings) { b in
                    HStack {
                        Text("\(b.family): \(b.root.display) · \(b.provenance)").font(.caption)
                        Spacer()
                        Button("Remove") {
                            model.preferences.bindings.removeAll { $0.id == b.id }
                            model.persist()
                        }
                    }
                }
            }
        }
    }
}
