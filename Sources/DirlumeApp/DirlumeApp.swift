// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import DirlumeCore
import SwiftUI

@main struct DirlumeApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate
    @State private var model: AppModel?
    @State private var startupError: String?
    init() {
        do {
            let model = try AppModel()
            _model = State(initialValue: model)
            ApplicationDelegate.model = model
        } catch {
            _startupError = State(initialValue: error.localizedDescription)
        }
    }
    var body: some Scene {
        WindowGroup {
            if let model {
                RootView(model: model).frame(minWidth: 1000, minHeight: 680).task {
                    #if DEBUG
                        if let fixture = FixtureOptions(arguments: CommandLine.arguments) {
                            await RenderFixture.render(fixture)
                            NSApplication.shared.terminate(nil)
                            return
                        }
                    #endif
                    await model.start()
                }
            } else {
                ContentUnavailableView(
                    "Dirlume could not open its local index", systemImage: "exclamationmark.triangle",
                    description: Text(startupError ?? "Unknown startup failure")
                ).padding(40)
            }
        }.windowStyle(.titleBar).defaultSize(width: 1280, height: 820)
            .commands {
                CommandGroup(after: .newItem) {
                    Button("Scan Folder…") { model?.scanner.chooseRoots() }.keyboardShortcut("o")
                    Button("Rescan") { if let roots = model?.session?.roots { model?.scanner.scan(roots) } }
                        .keyboardShortcut("r").disabled(model?.session == nil)
                    Divider()
                    Button("Saved Scans…") { model?.storage.showStorage = true }
                        .disabled(model?.scanner.scanning != false || model?.working != false)
                    Button("Scan Details…") { model?.scanner.reviewScanDetails() }
                        .disabled(model?.session == nil || model?.scanner.scanning != false)
                }
                CommandMenu("Go") {
                    Button("Enclosing Folder") { model?.browser.goUp() }.keyboardShortcut(.upArrow, modifiers: .command)
                    Button("Open Selected Folder") { model?.browser.openSelectedFolder() }.keyboardShortcut(
                        .downArrow, modifiers: .command)
                }
                CommandMenu("Analyze") {
                    Button("Update Suggestions") { model?.suggestions.classifyAll() }
                    Button("Find Duplicates") { model?.duplicates.analyze() }
                    if model?.preferences.showsBackupAuditing == true {
                        Divider()
                        Button("Check Time Machine") { model?.backups.auditTimeMachine() }
                    }
                }
            }
        Settings { if let model { AppSettingsView(model: model) } }
    }
}
struct RootView: View {
    @Bindable var model: AppModel
    @Bindable private var browser: BrowserModel
    @Bindable private var scanner: ScanController
    @Bindable private var storage: StorageModel
    @Bindable private var suggestions: SuggestionsModel
    @Bindable private var activity: ActivityModel
    init(model: AppModel) {
        self.model = model
        browser = model.browser
        scanner = model.scanner
        storage = model.storage
        suggestions = model.suggestions
        activity = model.activity
    }
    @Environment(\.colorScheme) private var colorScheme
    private var showsStartup: Bool {
        (scanner.showLocationChooser || model.session == nil) && model.workspace == .explorer && !scanner.scanning
    }
    var body: some View {
        NavigationSplitView {
            List(selection: $model.workspace) {
                ForEach(model.workspaces) { page in
                    // Selected rows draw on the accent fill; explicit colors keep the label legible there.
                    let color =
                        model.workspace == page
                        ? Color.white : colorScheme == .dark ? Color.white.opacity(0.85) : Color.primary
                    HStack(spacing: 8) {
                        Image(systemName: page.icon).foregroundStyle(color.opacity(0.8)).frame(width: 20)
                            .accessibilityHidden(true)
                        Text(page.rawValue).foregroundStyle(color)
                    }
                        .badge(badge(page)).tag(page)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            VStack(spacing: 0) {
                if showsStartup {
                    StartupLocationView(model: model)
                } else {
                    banner
                    Group {
                        switch model.workspace {
                        case .explorer: ExplorerView(model: model)
                        case .duplicates: DuplicateView(model: model)
                        case .protection: ProtectionView(model: model)
                        case .recommendations: FindingsView(model: model)
                        case .activity: ActivityView(model: model)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                bottomBar
            }
            .navigationTitle(showsStartup ? "Dirlume" : model.workspace.rawValue)
            .navigationSubtitle(showsStartup ? "" : browser.rootName)
        }
        .toolbar { toolbar }
        .searchable(text: $browser.search, placement: .toolbar, prompt: "Filter This Folder")
        .onChange(of: model.preferences.scanWorkers) { model.persist() }
        .sheet(isPresented: $storage.showStorage) { StorageView(model: model) }
        .sheet(isPresented: $scanner.showScanIssues) {
            ScanIssuesView(session: model.session, issues: scanner.scanIssues)
        }
        .onChange(of: model.evidenceEpoch) {
            guard !scanner.scanning, !model.mutationInProgress else { return }
            Task { await model.reloadEvidence() }
        }
        .alert(
            "Something Went Wrong",
            isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
        ) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .sheet(item: $activity.pendingPlan) { PlanReviewView(model: model, plan: $0) }
        .sheet(item: $suggestions.pendingSpotlightReview) { SpotlightReviewView(model: model, context: $0) }
        .sheet(item: $suggestions.pendingHomebrewReview) { HomebrewCleanupReviewView(model: model, context: $0) }
    }

    private func badge(_ page: Workspace) -> Text? {
        guard page == .recommendations else { return nil }
        let bytes = suggestions.estimatedBytes(suggestions.cleanupFindings)
        if bytes > 0 { return Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
        let count = suggestions.findings.count
        return count > 0 ? Text(count.formatted()) : nil
    }

    /// Only exceptional states get a banner: previous (cached) results, stale results and scan notices.
    @ViewBuilder private var banner: some View {
        if let notice = scanner.startupNotice {
            BannerView(text: notice, systemImage: "exclamationmark.triangle.fill") {
                Button("Dismiss") { scanner.startupNotice = nil }
            }
        } else if model.usingCachedResults || model.session?.state == .stale, let session = model.session {
            BannerView(
                text: model.session?.state == .stale
                    ? "Some items changed since this scan. Rescan before making more changes."
                    : "Showing results from \((session.finished ?? session.started).formatted(date: .abbreviated, time: .shortened)). Rescan before making changes.",
                systemImage: "clock.arrow.circlepath"
            ) {
                Button("Rescan") { scanner.scan(session.roots) }.disabled(model.mutationInProgress)
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if scanner.scanning {
            Divider()
            ScanStatusView(progress: scanner.scanProgress) { scanner.cancel() }
        } else if model.working {
            Divider()
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.status).lineLimit(1)
                Spacer()
                Button("Cancel") { model.cancelAll() }.controlSize(.small)
            }.font(.callout).padding(.horizontal, 12).frame(height: 32)
                .accessibilityElement(children: .combine)
        } else if !showsStartup && model.workspace != .explorer && !model.status.isEmpty {
            Divider()
            HStack {
                Text(model.status).foregroundStyle(.secondary).lineLimit(1).help(model.status)
                Spacer()
            }.font(.callout).padding(.horizontal, 12).frame(height: 30)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Rescan") { if let roots = model.session?.roots { scanner.scan(roots) } }
                    .disabled(scanner.scanning || model.mutationInProgress || model.session == nil)
                Button("Scan Folder…") { scanner.chooseRoots() }
                let recent = recentLocations
                if !recent.isEmpty {
                    Section("Recent") {
                        ForEach(recent, id: \.self) { roots in
                            Button(roots.map { PathPresentation.abbreviated($0) }.joined(separator: ", ")) {
                                scanner.scan(roots)
                            }
                        }
                    }
                }
                Divider()
                Button("Saved Scans…") { storage.showStorage = true }.disabled(scanner.scanning || model.working)
            } label: {
                Label("Location", systemImage: "folder")
            }
            .help("Scan a location")
            .disabled(model.mutationInProgress || (scanner.startupHasRun && !scanner.startupReady))
            Button {
                if let roots = model.session?.roots { scanner.scan(roots) }
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .help("Rescan (⌘R)")
            .disabled(scanner.scanning || model.mutationInProgress || model.session == nil)
            Menu {
                Button("Update Suggestions") { suggestions.classifyAll() }
                Button("Find Duplicates") { model.duplicates.analyze() }
                if model.preferences.showsBackupAuditing {
                    Button("Check Time Machine") { model.backups.auditTimeMachine() }
                }
                Divider()
                Menu("Export Report") {
                    Button("Markdown, Paths Hidden…") { model.export(markdown: true, redact: true) }
                    Button("JSON, Paths Hidden…") { model.export(markdown: false, redact: true) }
                    Divider()
                    Button("Markdown, Full Paths…") { model.export(markdown: true, redact: false) }
                    Button("JSON, Full Paths…") { model.export(markdown: false, redact: false) }
                }
            } label: {
                Label("Analyze", systemImage: "ellipsis.circle")
            }
            .help("Analyze and export")
            .disabled(model.working || scanner.scanning || model.session == nil)
            Button {
                activity.planTrash(browser.selectedEntries)
            } label: {
                Label("Move to Trash", systemImage: "trash")
            }
            .help("Review the selected items before moving them to the Trash (⌘⌫)")
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(model.workspace != .explorer || !model.canReviewTrash(browser.selectedEntries))
            if model.workspace == .explorer {
                Toggle(isOn: $browser.showInspector) {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help("Show or hide details")
            }
        }
    }
    /// Distinct locations of stored scans, most recent first, excluding the current one.
    private var recentLocations: [[FilePath]] {
        var seen: [[FilePath]] = []
        for session in model.sessions where session.roots != model.session?.roots && !seen.contains(session.roots) {
            seen.append(session.roots)
            if seen.count == 5 { break }
        }
        return seen
    }
}

/// A slim notice strip for exceptional states, with one optional action.
struct BannerView<Actions: View>: View {
    var text: String
    var systemImage: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(.orange).accessibilityHidden(true)
            Text(text).lineLimit(2)
            Spacer(minLength: 8)
            actions.controlSize(.small)
        }
        .font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.orange.opacity(0.1))
        .overlay(alignment: .bottom) { Divider() }
    }
}
