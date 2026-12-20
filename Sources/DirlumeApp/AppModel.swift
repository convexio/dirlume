// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import DirlumeCore
import FilesystemIndex
import Foundation
import Observation
import Recommendations

enum Workspace: String, CaseIterable, Identifiable {
    case explorer = "Disk Usage"
    case recommendations = "Suggestions"
    case duplicates = "Duplicates"
    case protection = "Backups"
    case activity = "Activity"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .explorer: "chart.pie"
        case .duplicates: "doc.on.doc"
        case .protection: "externaldrive.badge.timemachine"
        case .recommendations: "sparkles"
        case .activity: "clock.arrow.circlepath"
        }
    }
}

/// Owns the shared dependencies (index, journal, support directory, preferences, current scan session and
/// the single background operation) and composes the focused feature models. Coordination between those
/// models — evidence invalidation, scan completion and launch — lives here.
@MainActor @Observable final class AppModel {
    let store: IndexStore
    let executor: ActionExecutor
    let support: URL
    let currentBootSession = SystemIdentity.bootSession

    let scanner = ScanController()
    let browser = BrowserModel()
    let inspector = InspectorModel()
    let suggestions = SuggestionsModel()
    let backups = BackupsModel()
    let duplicates = DuplicatesModel()
    let activity = ActivityModel()
    let storage = StorageModel()

    var preferences = Preferences() {
        didSet {
            if oldValue.classificationKind != preferences.classificationKind
                || oldValue.recommendationKind != preferences.recommendationKind
            {
                invalidateEvidence()
            }
            if oldValue.showsBackupAuditing && !preferences.showsBackupAuditing {
                if workspace == .protection { workspace = .explorer }
                browser.policyFilter = ""
            }
        }
    }
    /// Sidebar destinations; Backups appears only when backup auditing is enabled.
    var workspaces: [Workspace] {
        Workspace.allCases.filter { $0 != .protection || preferences.showsBackupAuditing }
    }
    var workspace: Workspace = .explorer
    var sessions: [ScanSession] = []
    var session: ScanSession? {
        didSet {
            if oldValue?.id != session?.id || (oldValue?.state != .stale && session?.state == .stale) {
                resetExplorer()
                invalidateEvidence()
            }
        }
    }
    /// The displayed session is an older observation rather than the result of a fresh scan.
    var usingCachedResults = false
    /// The latest operation message; empty when there is nothing noteworthy to report.
    var status = ""
    var error: String?

    /// Increments whenever derived evidence is discarded; views observe it to reload the folder and inspector.
    private(set) var evidenceEpoch = 0
    private(set) var working = false
    private(set) var mutationInProgress = false
    var workCancel = Cancellation()
    @ObservationIgnored private var workUsesEvidence = true
    @ObservationIgnored private let job = LatestTask()
    /// Follow-up work (scans, reloads) started by the app and its feature models.
    @ObservationIgnored let tasks = TaskTracker()
    @ObservationIgnored private var pendingSuggestions: Task<Void, Never>?

    var totalsFinalized: Bool { session?.statistics?.totalsFinalized ?? (session?.state == .completed) }

    init(support: URL? = nil) throws {
        self.support =
            support
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dirlume")
        store = try IndexStore(path: self.support.appendingPathComponent("index.sqlite"))
        executor = try ActionExecutor(journalRoot: FilePath(self.support.appendingPathComponent("Journal")))
        let p = self.support.appendingPathComponent("preferences.json")
        if FileManager.default.fileExists(atPath: p.path) {
            preferences = try Codec.decoder().decode(Preferences.self, from: Data(contentsOf: p))
        } else if try !store.sessions(limit: 1).isEmpty {
            // Older installations could scan without ever saving preferences.
            preferences.scanRetention = 0
        }
        for model in [scanner, browser, inspector, suggestions, backups, duplicates, activity, storage] as [any AppFeature] {
            model.app = self
        }
        suggestions.loadHistory()
    }

    func persist() {
        do {
            let p = support.appendingPathComponent("preferences.json")
            try Codec.encoder().encode(preferences).write(to: p, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p.path)
        } catch { self.error = error.localizedDescription }
    }

    // MARK: Coordination

    /// Discards everything derived from the current session, preferences and selected backup definition.
    func invalidateEvidence() {
        evidenceEpoch += 1
        browser.cancelLoads()
        inspector.reset()
        if workUsesEvidence {
            job.cancel()
            workCancel.cancel()
        }
        pendingSuggestions?.cancel()
        pendingSuggestions = nil
        suggestions.resetEvidence()
        duplicates.reset()
        backups.resetEvidence()
        activity.pendingPlan = nil
    }
    func resetExplorer() {
        browser.reset()
        inspector.inspected = nil
    }
    /// Inspects the browser's primary selection.
    func inspectSelection() async { await inspector.inspect(browser.primarySelection) }
    /// Reloads the current folder page, then re-inspects the selection against fresh evidence.
    func reloadEvidence() async {
        await browser.load()
        await inspectSelection()
    }

    /// Launch: reconcile the journal, show the latest usable scan, then refresh the remembered location.
    func start() async {
        guard !scanner.startupHasRun else { return }
        scanner.startupHasRun = true
        do {
            let store = store
            let executor = executor
            let value = try await Task.detached {
                _ = try executor.reconcile()
                return (try store.sessions(), try executor.records())
            }.value
            sessions = value.0
            activity.records = value.1
            session = sessions.first(where: ScanController.usableCache) ?? sessions.first
            usingCachedResults = session != nil
            await browser.load()
            let roots = preferences.startupRoots.isEmpty ? session?.roots ?? [] : preferences.startupRoots
            let availability =
                roots.isEmpty || !preferences.rescanOnLaunch
                ? nil
                : await Task.detached { ScanController.startupAvailability(roots) }.value
            scanner.startupReady = true
            if let requested = scanner.takeRequestedRoots() {
                scanner.scan(requested)
            } else if !roots.isEmpty && preferences.rescanOnLaunch && availability == nil {
                scanner.scan(roots)
            } else {
                scanner.startupNotice = availability
                scanner.showLocationChooser = true
            }
        } catch {
            scanner.startupReady = true
            scanner.startupNotice = "Could not prepare the previous scan: " + error.localizedDescription
            scanner.showLocationChooser = true
        }
    }

    /// Scan completion: show the resulting session, then run a queued scan or refresh suggestions.
    func scanFinished(_ completed: ScanSession?) async {
        await browser.load()
        scanner.endScan()
        if let next = scanner.takeRequestedRoots() {
            scanner.scan(next)
        } else if let completed, session?.id == completed.id, ScanController.usableCache(completed) {
            scheduleSuggestions(generation: completed.id)
        }
    }

    /// Classifies the new generation once the running operation finishes, unless evidence changes first.
    func scheduleSuggestions(generation: Int64) {
        if !working {
            suggestions.classifyAll()
            return
        }
        pendingSuggestions?.cancel()
        pendingSuggestions = tasks.track { [self] in
            while working {
                await job.settle()
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled, session?.id == generation, !scanner.scanning, !usingCachedResults else {
                return
            }
            suggestions.classifyAll()
        }
    }

    /// Displays a stored scan as previous results.
    func openSession(_ stored: ScanSession) {
        scanner.startupNotice = nil
        usingCachedResults = true
        scanner.showLocationChooser = false
        session = stored
        workspace = .explorer
        tasks.track { await self.browser.load() }
    }

    var selectionRequiresToolMaintenance: Bool { requiresToolMaintenance(browser.selectedEntries) }
    /// Whether any of the entries overlaps a tool-managed cache, which is maintained by its tool instead of Trash.
    func requiresToolMaintenance(_ entries: [FileEntry]) -> Bool {
        var roots = suggestions.findings.filter(\.isToolMaintenance).map(\.path)
        if let inspected = inspector.inspected, inspector.classifications.contains(where: \.isToolManagedCache) {
            roots.append(inspected.path)
        }
        return entries.contains { entry in
            roots.contains { $0.contains(entry.path) || entry.path.contains($0) }
        }
    }
    /// Whether the entries can enter the reviewed Trash flow from current, fresh scan results.
    func canReviewTrash(_ entries: [FileEntry]) -> Bool {
        !entries.isEmpty && !usingCachedResults && !working && !scanner.scanning && session?.state != .stale
            && !requiresToolMaintenance(entries)
    }

    // MARK: Background operations

    /// Runs one cancellable background operation at a time. Evidence-derived results publish only if the
    /// evidence they were computed from is still current; scans block evidence work and mutations.
    func perform<T: Sendable>(
        _ message: String, usesEvidence: Bool = true, mutating: Bool = false,
        work: @escaping @Sendable (Cancellation) throws -> T,
        completion: @escaping @MainActor (T) -> Void
    ) {
        guard !working, (!mutating && !usesEvidence) || !scanner.scanning else { return }
        working = true
        workUsesEvidence = usesEvidence
        mutationInProgress = mutating
        status = message
        workCancel = Cancellation()
        let cancel = workCancel
        job.run { token in
            let result = await Task.detached { Result<T, any Error> { try work(cancel) } }.value
            let current = !usesEvidence || self.job.isCurrent(token)
            switch result {
            case .success(let value):
                if self.status == message { self.status = "" }
                if current && (!usesEvidence || !self.scanner.scanning) { completion(value) }
            case .failure(let error):
                if current {
                    if error is CancellationError {
                        self.status = "Cancelled."
                    } else {
                        self.error = error.localizedDescription
                        self.status = ""
                    }
                }
            }
            self.mutationInProgress = false
            self.working = false
        }
    }
    /// Awaits every scan, operation, query, inspection and follow-up the app started, until none remains.
    /// Tests use this instead of polling `working`.
    func settle() async {
        while true {
            let followUps = await tasks.settle()
            let operations = await job.settle()
            let queries = await browser.queries.settle()
            let inspections = await inspector.inspections.settle()
            if !(followUps || operations || queries || inspections) { return }
        }
    }
    /// Cancels the running scan and background operation.
    func cancelAll() {
        scanner.cancel()
        workCancel.cancel()
    }
}

/// A feature model composed by `AppModel`; it reaches shared dependencies through `app`.
@MainActor protocol AppFeature: AnyObject {
    var app: AppModel! { get set }
}
