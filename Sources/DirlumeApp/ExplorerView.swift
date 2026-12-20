// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import BackupAudit
import Classification
import DirlumeCore
import FilesystemIndex
import SwiftUI

struct ExplorerView: View {
    var model: AppModel
    @Bindable var browser: BrowserModel
    init(model: AppModel) {
        self.model = model
        browser = model.browser
    }
    var body: some View {
        GeometryReader { geometry in
            HSplitView {
                VStack(spacing: 0) {
                    BrowserHeader(model: model, compact: geometry.size.width < 1000)
                    if browser.showTreemap { map(height: min(260, max(140, geometry.size.height * 0.3))) }
                    table
                    if !model.scanner.scanning {
                        Divider()
                        ExplorerStatusLine(model: model)
                    }
                }.frame(minWidth: 530)
                if browser.showInspector && geometry.size.width >= 1000 {
                    InspectorView(model: model).frame(minWidth: 260, idealWidth: 300, maxWidth: 360)
                }
            }
        }
        .onChange(of: browser.sortOrder) { if let first = browser.sortOrder.first { browser.order = first.key } }
        .onChange(of: browser.measure) {
            if browser.order != .name {
                browser.sortOrder = [BrowserSort(key: browser.measureOrder, order: .reverse)]
                browser.order = browser.measureOrder
            }
        }
        .onChange(of: browser.selected) { Task { await model.inspectSelection() } }
        .task(id: browser.queryKey) {
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { await browser.load() }
        }
    }

    @ViewBuilder private func map(height: CGFloat) -> some View {
        if model.totalsFinalized {
            DiskTreemap(
                entries: browser.treemapEntries, children: browser.treemapChildren, measure: browser.measure,
                selected: browser.selected, total: browser.treemapTotal,
                select: { browser.selected = [$0] },
                enter: { id in
                    if let e = browser.treemapEntries.first(where: { $0.id == id }) { browser.enter(e) }
                }
            ).frame(height: height).padding(.horizontal, 12).padding(.bottom, 10)
        } else {
            Label(
                model.scanner.scanning
                    ? "The folder map appears when the scan finishes."
                    : "Folder sizes are incomplete. Rescan to see the folder map.",
                systemImage: "square.grid.2x2"
            )
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.bottom, 10)
        }
    }

    private var table: some View {
        Table(browser.entries, selection: $browser.selected, sortOrder: $browser.sortOrder) {
            TableColumn("Name", sortUsing: BrowserSort(key: .name, order: .forward)) { e in
                HStack(spacing: 6) {
                    Image(systemName: icon(e)).foregroundStyle(e.kind == .directory ? Color.accentColor : .secondary)
                        .frame(width: 16).accessibilityHidden(true)
                    Text(e.name).lineLimit(1).truncationMode(.middle)
                    if e.cloud {
                        Image(systemName: "icloud").foregroundStyle(.secondary).help("Stored in iCloud; not downloaded")
                            .accessibilityLabel("Online-only")
                    }
                    if let warning = warning(e) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).imageScale(.small)
                            .help(warning).accessibilityLabel(warning)
                    }
                }
                .help(e.path.display)
                .contentShape(Rectangle()).onTapGesture(count: 2) { browser.enter(e) }
                .onAppear { if e.id == browser.entries.last?.id { Task { await browser.loadMore() } } }
            }.width(min: 160, ideal: 280)
            TableColumn(browser.measureTitle, sortUsing: BrowserSort(key: browser.measureOrder, order: .reverse)) { e in
                Text(browser.sizeLabel(e)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    .foregroundStyle(e.ownsObject ? .primary : .secondary)
                    .help(e.ownsObject ? "" : "Hard link: its size is counted under another path.")
            }.width(min: 70, ideal: 84)
            TableColumn("") { e in
                if let fraction = browser.fractionOfFolder(e) {
                    ShareBar(fraction: fraction)
                        .help(fraction.formatted(.percent.precision(.fractionLength(1))) + " of this folder")
                        .accessibilityLabel(fraction.formatted(.percent.precision(.fractionLength(0))) + " of this folder")
                }
            }.width(min: 50, ideal: 70, max: 110)
            TableColumn("Kind") { e in
                HStack(spacing: 5) {
                    Text(browser.kindLabel(e)).lineLimit(1).foregroundStyle(.secondary)
                    switch model.suggestions.badge(for: e.id) {
                    case .cleanup:
                        Image(systemName: "sparkles").foregroundStyle(.green).imageScale(.small)
                            .help("Suggested for cleanup — see Suggestions").accessibilityLabel("Cleanup suggestion")
                    case .toolMaintenance:
                        Image(systemName: "wrench.and.screwdriver").foregroundStyle(.secondary).imageScale(.small)
                            .help("Managed by its tool — clean it with the tool’s own command")
                            .accessibilityLabel("Tool-managed cache")
                    case nil: EmptyView()
                    }
                }
            }.width(min: 90, ideal: 170)
            TableColumn("Files") { e in
                Text(e.kind == .directory && !model.totalsFinalized ? "—" : e.fileCount.formatted())
                    .monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
            }.width(min: 44, ideal: 64)
        }
        .alternatingRowBackgrounds(.disabled)
        .overlay {
            if browser.entries.isEmpty && !model.scanner.scanning && !browser.filterLabels.isEmpty {
                ContentUnavailableView {
                    Label(
                        browser.minimumInvalid ? "Check the Minimum Size" : "No Matching Items",
                        systemImage: "line.3.horizontal.decrease")
                } description: {
                    Text(browser.minimumInvalid ? "Enter a size such as 10m." : "Try different filters.")
                } actions: {
                    Button("Clear Filters") { browser.clearFilters() }
                }
            }
        }
        .contextMenu(forSelectionType: Int64.self) { ids in
            let chosen = browser.entries.filter { ids.contains($0.id) }
            if chosen.count == 1, let e = chosen.first, e.kind == .directory {
                Button("Open") { browser.enter(e) }
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(chosen.map(\.path.url)) }
            Button("Copy Path") { copy(chosen.map(\.path.display).joined(separator: "\n")) }
            Divider()
            Button("Move to Trash…") { model.activity.planTrash(chosen) }
                .disabled(!model.canReviewTrash(chosen))
        } primaryAction: { ids in
            if let e = browser.entries.first(where: { ids.contains($0.id) }) { browser.enter(e) }
        }
    }

    private func icon(_ e: FileEntry) -> String {
        switch e.kind {
        case .directory: e.package ? "shippingbox" : "folder.fill"
        case .symlink: "arrow.up.right.square"
        default: "doc"
        }
    }
    /// Only exceptional rows get a warning: unreadable, partially measured, unknown size or another volume.
    private func warning(_ e: FileEntry) -> String? {
        if e.scanSkipReason == .filesystemBoundary { return "On another volume — not included in this scan" }
        if let error = e.error { return "Couldn’t be fully read: " + error }
        if e.unknownCount > 0 {
            return "\(e.unknownCount.formatted()) item\(e.unknownCount == 1 ? "" : "s") inside couldn’t be measured; size may be larger"
        }
        if e.kind == .file && !browser.hasMeasure(e) { return "Size unknown" }
        return nil
    }
}

/// A compact share-of-folder bar.
struct ShareBar: View {
    var fraction: Double
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(Color.accentColor.opacity(0.75))
                    .frame(width: max(2, geometry.size.width * fraction))
            }
        }.frame(height: 6)
    }
}

/// One line under the table: folder totals and scan age, with exceptional states highlighted.
struct ExplorerStatusLine: View {
    var model: AppModel
    private var browser: BrowserModel { model.browser }
    var body: some View {
        HStack(spacing: 8) {
            if let session = model.session, !model.scanner.scanning {
                summary(session)
                if let problem = problem(session) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).labelStyle(.titleAndIcon)
                    Button("Details…") { model.scanner.reviewScanDetails() }
                        .buttonStyle(.link).disabled(model.working)
                }
            }
            Spacer(minLength: 8)
            if !model.status.isEmpty && !model.working {
                Text(model.status).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    .help(model.status)
            }
        }
        .font(.callout).lineLimit(1)
        .padding(.horizontal, 12).frame(height: 30)
    }
    @ViewBuilder private func summary(_ session: ScanSession) -> some View {
        HStack(spacing: 0) {
            if let totals = browser.directoryTotals {
                Text(size(totals))
                Text(" · \(totals.files.formatted()) files")
            } else {
                Text("Folder sizes pending").help("Rescan to finish measuring folder sizes.")
            }
            if !browser.filterLabels.isEmpty || browser.largest {
                Text(" · \(browser.entries.count.formatted())\(browser.nextCursor == nil ? "" : "+") shown")
            }
            if browser.reachedRowLimit {
                Text(" · first \(BrowserModel.rowLimit.formatted()) shown")
                    .help("Use filters or Largest Files to find specific items.")
            }
            Text(" · ")
            Text("scanned ")
            Text(session.finished ?? session.started, format: .relative(presentation: .named))
        }
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .help(browser.currentPath)
    }
    private func size(_ totals: DirectoryTotals) -> String {
        let bytes = browser.measure == .allocated ? totals.allocated : browser.measure == .logical ? totals.logical : totals.data
        let value = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return browser.measure == .allocated ? value + " on disk" : value
    }
    private func problem(_ session: ScanSession) -> String? {
        if let unknown = browser.directoryTotals?.unknown, unknown > 0 {
            return "\(unknown.formatted()) item\(unknown == 1 ? "" : "s") couldn’t be measured"
        }
        if session.errors > 0 {
            return "\(session.errors.formatted()) item\(session.errors == 1 ? "" : "s") couldn’t be read"
        }
        if session.state != .completed && session.state != .stale { return "Scan incomplete" }
        return nil
    }
}

struct InspectorView: View {
    var model: AppModel
    private var inspector: InspectorModel { model.inspector }
    var body: some View {
        ScrollView {
            if let e = inspector.inspected {
                VStack(alignment: .leading, spacing: 16) {
                    header(e)
                    section("Size") { sizeRows(e) }
                    section("Kind") { kindRows(e) }
                    SpotlightInspectorView(model: model)
                    if model.preferences.showsBackupAuditing { section("Backups") { backupRows(e) } }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ContentUnavailableView(
                    "No Selection", systemImage: "sidebar.right",
                    description: Text("Select an item to see its details.")
                ).padding(.top, 60)
            }
        }
    }
    private func header(_ e: FileEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: e.path.display)).resizable()
                    .frame(width: 40, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.headline).lineLimit(2).textSelection(.enabled)
                    Text(PathPresentation.abbreviated(e.path.parent)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).help(e.path.display).textSelection(.enabled)
                }
            }
            HStack {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([e.path.url]) }
                Button("Move to Trash…") { model.activity.planTrash(model.browser.selectedEntries) }
                    .disabled(!model.canReviewTrash(model.browser.selectedEntries))
                    .help(
                        model.selectionRequiresToolMaintenance
                            ? "This cache is managed by its tool. Use the tool’s own cleanup command."
                            : "Review the selected items before moving them to the Trash.")
            }.controlSize(.small)
        }
    }
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func sizeRows(_ e: FileEntry) -> some View {
        if e.kind == .directory && !model.totalsFinalized {
            Text("Available when the scan finishes.").foregroundStyle(.secondary)
        } else {
            value("On disk", e.kind == .directory ? e.allocatedTotal : e.allocated)
            value("Logical", e.kind == .directory ? e.logicalTotal : e.logical)
            if e.kind == .directory {
                row("Files", e.fileCount.formatted())
            }
        }
        if e.unknownCount > 0 {
            Label("Some contents couldn’t be measured.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        if let error = e.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        if e.cloud { Label("Stored in iCloud", systemImage: "icloud").foregroundStyle(.secondary) }
        if !e.ownsObject {
            Text("Hard link: its size is counted under another path.").foregroundStyle(.secondary)
        }
        DisclosureGroup("Details") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Measured " + e.observedAt.formatted(date: .abbreviated, time: .shortened))
                if e.kind == .file { value("Data fork", e.dataFork) }
                if let source = e.measurementSource { Text(source) }
                if let filesystem = e.filesystem { Text("Filesystem: " + filesystem) }
                Text("Deleting may free less than the size on disk when storage is shared or kept in snapshots.")
            }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        }.font(.caption)
    }
    @ViewBuilder private func kindRows(_ e: FileEntry) -> some View {
        if inspector.inspectionInProgress {
            ProgressView().controlSize(.small)
        } else if inspector.classifications.isEmpty {
            Text(model.browser.kindLabel(e))
            if e.package { Text("Apps and packages are best reviewed as a whole.").foregroundStyle(.secondary) }
            if !inspector.classificationDiagnostics.isEmpty {
                DisclosureGroup("Details") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(inspector.classificationDiagnostics) { Text($0.message) }
                    }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }.font(.caption)
            }
        }
        ForEach(inspector.classifications) { c in
            VStack(alignment: .leading, spacing: 6) {
                Text(c.friendlyTitle).fontWeight(.medium)
                Text(c.friendlyRegeneration).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if c.isToolManagedCache, let command = c.maintenanceCommand(for: e.path) {
                    Text("Clean it with its own tool in Terminal:").foregroundStyle(.secondary)
                    Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
                }
                if c.isHomebrewDownloads {
                    Button("Review Homebrew Cleanup…") { model.suggestions.reviewHomebrew(e) }
                        .disabled(model.usingCachedResults || model.working || model.scanner.scanning)
                }
                DisclosureGroup("Details") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Confidence: " + c.confidence.rawValue)
                        ForEach(c.evidence, id: \.self) { Text($0) }
                        Text(c.modificationEvidence)
                        Text(c.risk)
                        if !c.isCleanupCandidate && !c.isToolManagedCache { Text("No cleanup suggested.") }
                    }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.font(.caption)
            }
        }
    }
    @ViewBuilder private func backupRows(_ e: FileEntry) -> some View {
        Text(inspector.inspectionInProgress ? "Checking…" : inspector.backupPolicyLabel)
        DisclosureGroup("Details") {
            VStack(alignment: .leading, spacing: 4) {
                Text(inspector.policy?.reason ?? "Check Time Machine to inspect exclusion status.")
                Text("macOS backup exclusions are also honored by compatible tools such as Seponio (restic --exclude-macos-backup).")
            }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.font(.caption)
        HStack {
            Button("Mark as Important") { model.backups.protect(e) }
            Menu("Time Machine") {
                Button("Exclude from Time Machine…") { model.activity.planTimeMachine(excluded: true) }
                Button("Include in Time Machine…") { model.activity.planTimeMachine(excluded: false) }
            }.fixedSize().disabled(model.usingCachedResults || model.working || model.scanner.scanning)
        }.controlSize(.small)
    }
    private func value(_ label: String, _ n: Int64?) -> some View {
        row(label, n.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Unknown")
    }
    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
}

func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
