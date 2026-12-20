// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import AppKit
import Classification
import DirlumeCore
import Recommendations
import Reporting
import SwiftUI

struct PlanReviewView: View {
    var model: AppModel
    let plan: ActionPlan
    @Environment(\.dismiss) private var dismiss
    @State private var acknowledged = false
    private var trashOnly: Bool { plan.operations.allSatisfy { $0.kind == .trash } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: trashOnly ? "trash.circle.fill" : "externaldrive.badge.timemachine")
                    .font(.system(size: 40)).foregroundStyle(trashOnly ? Color.red : Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title3.bold())
                    Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            List {
                ForEach(plan.operations) { op in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: op.source.display)).resizable()
                            .frame(width: 24, height: 24).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(op.source.url.lastPathComponent).fontWeight(.medium).lineLimit(1)
                            Text(PathPresentation.abbreviated(op.source.parent)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).help(op.source.display)
                            if op.kind != .trash {
                                Text(op.kind == .timeMachineExclude ? "Exclude from Time Machine" : "Include in Time Machine")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(op.retained, id: \.path) {
                                Text("Keeping " + PathPresentation.abbreviated($0.path)).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(size(op.allocatedBytes)).monospacedDigit().foregroundStyle(.secondary)
                    }.padding(.vertical, 2)
                }
            }
            .listStyle(.bordered)
            .frame(minHeight: 80, idealHeight: min(300, CGFloat(plan.operations.count) * 46 + 12))
            DisclosureGroup("Details") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(plan.assumptions, id: \.self) { Text("• " + $0) }
                        ForEach(plan.operations) { op in
                            Text(op.source.display).fontWeight(.medium).padding(.top, 4)
                            Text(
                                "\(op.manifest.count.formatted()) entries · \(op.logicalBytes.formatted()) bytes logical · \(op.allocatedBytes.formatted()) bytes on disk"
                            )
                            if let staging = op.staging {
                                Text("Held at " + staging.display + " until it’s safely in the Trash.")
                            }
                            if op.kind != .trash {
                                Text(
                                    "Currently: \(op.beforePolicy?.rawValue ?? "unknown"). Only this item changes; folders above it may still exclude it."
                                )
                            }
                            ForEach(Array(op.manifest.prefix(200).enumerated()), id: \.offset) { _, item in
                                Text(op.source.display + String(decoding: item.relative, as: UTF8.self))
                                    .font(.caption.monospaced())
                            }
                            if op.manifest.count > 200 {
                                Text("… and \((op.manifest.count - 200).formatted()) more. Export the plan for the full list.")
                            }
                        }
                        Text("Plan \(plan.id.uuidString) · version \(plan.version) · scan \(plan.generation)")
                        Button("Export Plan…") { exportPlan() }
                    }
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 200)
            }
            Toggle(
                trashOnly
                    ? "I’ve checked these items, closed apps that use them, and know how to recreate them."
                    : "I’ve checked this change.",
                isOn: $acknowledged)
            HStack {
                Spacer()
                Button("Cancel") {
                    model.activity.pendingPlan = nil
                    dismiss()
                }.keyboardShortcut(.cancelAction)
                Button(trashOnly ? "Move to Trash" : "Apply Change") {
                    model.activity.execute(plan)
                    dismiss()
                }
                .buttonStyle(.borderedProminent).tint(trashOnly ? .red : .accentColor)
                .disabled(!acknowledged || model.working).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 600).fixedSize(horizontal: false, vertical: true)
    }
    private var title: String {
        let count = plan.operations.count
        guard trashOnly else { return "Change Time Machine Settings?" }
        return count == 1
            ? "Move “\(plan.operations[0].source.url.lastPathComponent)” to the Trash?"
            : "Move \(count) items to the Trash?"
    }
    private var subtitle: String {
        guard trashOnly else { return "Time Machine will back up this item differently from now on. Existing backups stay." }
        let total = plan.operations.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        return "About \(size(total)). You can put items back from the Activity list or the Trash."
    }
    private func exportPlan() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Dirlume-action-plan.json"
        if panel.runModal() == .OK, let url = panel.url {
            do { try Codec.encoder().encode(plan).write(to: url, options: .atomic) } catch {
                model.error = error.localizedDescription
            }
        }
    }
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
struct ActivityView: View {
    @Bindable var model: AppModel
    var body: some View {
        if model.activity.records.isEmpty {
            ContentUnavailableView(
                "No Activity Yet", systemImage: "clock.arrow.circlepath",
                description: Text("Items you move to the Trash with Dirlume appear here, so you can put them back.")
            ).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(model.activity.records) { record in
                let op = record.plan.operations.first(where: { $0.id == record.operationID })
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: icon(record)).foregroundStyle(attention(record) ? Color.orange : Color.secondary)
                        .frame(width: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(op.map { $0.source.url.lastPathComponent } ?? record.phaseTitle).fontWeight(.medium)
                            Text(record.phaseTitle).foregroundStyle(attention(record) ? .orange : .secondary)
                        }
                        if let op {
                            Text(PathPresentation.abbreviated(op.source)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).help(op.source.display).textSelection(.enabled)
                        }
                        if attention(record) || record.phase == .refused {
                            Text(record.message).font(.caption).lineLimit(3)
                        }
                        if record.phase == .held, let stage = op?.staging {
                            Button("Show Held Item") { NSWorkspace.shared.activateFileViewerSelecting([stage.url]) }
                                .controlSize(.small)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(record.updated.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                            .foregroundStyle(.secondary)
                        if [.held, .completed].contains(record.phase), record.capturedToken != nil, op?.kind == .trash {
                            Button("Put Back") { model.activity.restore(record) }.disabled(model.working)
                                .help("Restore to its original location without overwriting anything")
                        }
                    }
                }
                .padding(.vertical, 4)
                .contextMenu {
                    if let trash = record.trashLocation {
                        Button("Show in Trash") { NSWorkspace.shared.activateFileViewerSelecting([trash.url]) }
                    }
                    if let op { Button("Copy Original Path") { copy(op.source.display) } }
                }
                .help(record.message)
            }
            .listStyle(.inset)
        }
    }
    private func attention(_ record: ExecutionRecord) -> Bool { [.held, .outcomeUnknown].contains(record.phase) }
    private func icon(_ record: ExecutionRecord) -> String {
        switch record.phase {
        case .completed: "trash"
        case .restored: "arrow.uturn.backward"
        case .held, .outcomeUnknown: "exclamationmark.triangle.fill"
        case .refused, .cancelled: "xmark.circle"
        default: "clock"
        }
    }
}
struct FindingsView: View {
    @Bindable var model: AppModel
    @State private var spotlightExpanded = false
    @State private var showReviewed = false
    private var suggestions: SuggestionsModel { model.suggestions }
    private var busy: Bool { model.usingCachedResults || model.working || model.scanner.scanning }
    var body: some View {
        let cleanup = suggestions.cleanupFindings
        let tools = suggestions.toolFindings
        let spotlight = suggestions.spotlightFindings(includeReviewed: showReviewed)
        let other = suggestions.findings.filter {
            !$0.isCleanupCandidate && !$0.isToolMaintenance && !$0.isSpotlightReview
        }
        VStack(alignment: .leading, spacing: 0) {
            if suggestions.findings.isEmpty {
                ContentUnavailableView {
                    Label(model.working ? "Looking for Suggestions…" : "No Suggestions", systemImage: "sparkles")
                } description: {
                    Text(
                        model.session == nil
                            ? "Scan a location first."
                            : "Dirlume looks for caches, build folders and downloads that tools can recreate.")
                } actions: {
                    if model.working {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Look for Suggestions") { suggestions.classifyAll() }
                            .disabled(busy || model.session == nil)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                summary(cleanup: cleanup, tools: tools).padding(20)
                Divider()
                List {
                    if !cleanup.isEmpty {
                        Section("Caches and Build Files") { ForEach(cleanup) { cleanupRow($0) } }
                    }
                    if !tools.isEmpty {
                        Section("Cleaned by Their Own Tools") { ForEach(tools) { toolRow($0) } }
                    }
                    if !other.isEmpty {
                        Section("Other") { ForEach(other) { otherRow($0) } }
                    }
                    Section {
                        DisclosureGroup(isExpanded: $spotlightExpanded) {
                            Toggle("Show folders you already reviewed", isOn: $showReviewed).controlSize(.small)
                            if spotlight.isEmpty {
                                Text("No folders to review.").foregroundStyle(.secondary)
                            }
                            ForEach(spotlight) { spotlightRow($0) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("Spotlight Search")
                                    if !spotlight.isEmpty { Text(spotlight.count.formatted()).foregroundStyle(.secondary) }
                                }
                                Text("Folders with many generated files you may want to hide from Spotlight.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if suggestions.spotlightHistoryError != nil {
                            Label(
                                "Your saved Spotlight choices couldn’t be read.",
                                systemImage: "exclamationmark.triangle.fill"
                            ).foregroundStyle(.orange).font(.caption)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func summary(cleanup: [Recommendation], tools: [Recommendation]) -> some View {
        let bytes = suggestions.estimatedBytes(cleanup)
        let toolBytes = suggestions.estimatedBytes(tools)
        let reviewable = cleanup.filter { !$0.isHomebrewDownloads }
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(bytes > 0 ? "You can free about \(size(bytes))" : "Nothing to clean up right now")
                    .font(.title2.bold())
                Text(
                    bytes > 0
                        ? "Estimated from \(cleanup.count) item\(cleanup.count == 1 ? "" : "s") that tools can recreate. You review everything before it’s moved to the Trash."
                        : toolBytes > 0
                            ? "\(size(toolBytes)) is in caches that their own tools can clean."
                            : "Review the other suggestions below."
                )
                .foregroundStyle(.secondary).lineLimit(2)
                .help("Sizes are from the last scan. Shared storage and snapshots can mean less space is freed.")
            }
            Spacer()
            Button {
                suggestions.classifyAll()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Update Suggestions").accessibilityLabel("Update suggestions").disabled(busy)
            if !reviewable.isEmpty {
                Button("Review All…") { suggestions.reviewCleanup(reviewable) }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
                    .help("Review every item before moving it to the Trash")
            }
        }
    }

    private func itemLabel(_ finding: Recommendation) -> some View {
        let detail = suggestions.details[finding.entryID]
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: finding.path.display)).resizable()
                .frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(finding.path.url.lastPathComponent).fontWeight(.medium).lineLimit(1)
                    if let title = detail?.title { Text(title).foregroundStyle(.secondary).lineLimit(1) }
                }
                Text(PathPresentation.abbreviated(finding.path.parent)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(finding.path.display)
                if let summary = detail?.summary {
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .help(finding.consequences)
                }
            }
        }
    }
    private func sizeText(_ finding: Recommendation) -> some View {
        Text(suggestions.details[finding.entryID].map { size($0.allocated) } ?? "")
            .monospacedDigit().frame(minWidth: 64, alignment: .trailing)
    }

    private func cleanupRow(_ finding: Recommendation) -> some View {
        HStack(spacing: 12) {
            itemLabel(finding)
            Spacer(minLength: 8)
            sizeText(finding)
            Button("Review…") {
                if finding.isHomebrewDownloads {
                    suggestions.reviewHomebrew(finding)
                } else {
                    suggestions.reviewCleanup([finding])
                }
            }.disabled(busy)
                .help(
                    finding.isHomebrewDownloads
                        ? "Preview what Homebrew would remove" : "Review before moving to the Trash")
        }
        .padding(.vertical, 4)
        .contextMenu { revealMenu(finding) }
    }
    private func toolRow(_ finding: Recommendation) -> some View {
        HStack(spacing: 12) {
            itemLabel(finding)
            Spacer(minLength: 8)
            sizeText(finding)
            ToolCommandButton(finding: finding)
        }
        .padding(.vertical, 4)
        .contextMenu { revealMenu(finding) }
    }
    private func otherRow(_ finding: Recommendation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(PathPresentation.abbreviated(finding.path)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .help(finding.path.display)
            Text(finding.explanation)
                .font(.caption).foregroundStyle(.secondary)
                .help(finding.consequences)
        }
        .padding(.vertical, 4)
        .contextMenu { revealMenu(finding) }
    }
    private func spotlightRow(_ finding: Recommendation) -> some View {
        let evidence = suggestions.spotlightEvidence(finding)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(PathPresentation.abbreviated(finding.path)).fontWeight(.medium).lineLimit(1)
                    .truncationMode(.middle).help(finding.path.display)
                Text(
                    "\(finding.spotlight?.observedFiles.formatted() ?? "Many") files"
                        + (evidence.decision.map { " · " + $0.plainTitle } ?? "")
                ).font(.caption).foregroundStyle(.secondary).help(evidence.reason)
            }
            Spacer(minLength: 8)
            if evidence.decision != nil {
                Button("Suggest Again") { suggestions.resetSpotlight(finding.path) }.disabled(model.working)
            }
            Button("Review…") { suggestions.reviewSpotlight(finding) }.disabled(busy)
        }
        .padding(.vertical, 2)
        .contextMenu { revealMenu(finding) }
    }
    @ViewBuilder private func revealMenu(_ finding: Recommendation) -> some View {
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([finding.path.url]) }
        Button("Copy Path") { copy(finding.path.display) }
    }
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// Shows the owning tool's maintenance command; Dirlume never runs it.
struct ToolCommandButton: View {
    var finding: Recommendation
    @State private var shown = false
    private var commands: [String] {
        finding.ruleIDs.compactMap { ToolCacheMaintenance.command(ruleID: $0, root: finding.path) }
    }
    var body: some View {
        Button("Show Command") { shown.toggle() }
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Clean this with its own tool").font(.headline)
                    Text(finding.consequences).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if commands.isEmpty {
                        Text("Use the tool’s own cleanup command.").foregroundStyle(.secondary)
                    }
                    ForEach(commands, id: \.self) { command in
                        HStack {
                            Text(command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button {
                                copy(command)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }.buttonStyle(.borderless).help("Copy").accessibilityLabel("Copy command")
                        }
                        .padding(8).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                    Text("Run it in Terminal. Dirlume doesn’t run it for you.").font(.caption)
                        .foregroundStyle(.secondary)
                }.padding(16).frame(width: 400)
            }
    }
}

extension SpotlightReviewDecision {
    /// User-facing wording; the persisted decisions and report titles are unchanged.
    var plainTitle: String {
        switch self {
        case .excluded: "You added it to Spotlight Privacy"
        case .keepSearchable: "Kept searchable"
        case .dismissed: "Not suggested again"
        }
    }
}

extension ExecutionRecord {
    var phaseTitle: String {
        switch phase {
        case .prepared: "Ready for review"
        case .capturing, .captured, .trashing: "In progress"
        case .completed:
            plan.operations.first(where: { $0.id == operationID })?.kind == .trash ? "Moved to Trash" : "Change applied"
        case .held: "Needs attention"
        case .refused: "Not changed"
        case .cancelled: "Cancelled"
        case .outcomeUnknown: "Unclear result — check before continuing"
        case .restored: "Put back"
        }
    }
}
