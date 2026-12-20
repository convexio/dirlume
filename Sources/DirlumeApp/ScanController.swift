// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import AppKit
import Darwin
import DirlumeCore
import FilesystemIndex
import Observation

/// Scan lifecycle: startup state, running a scan with progress, queued location requests and scan details.
@MainActor @Observable final class ScanController: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    private(set) var scanning = false
    var scanProgress: ScanProgress?
    private(set) var cancellation = Cancellation()
    @ObservationIgnored private var requestedRoots: [FilePath]?
    var startupHasRun = false
    var startupReady = false
    var showLocationChooser = false
    var startupNotice: String?
    var showScanIssues = false
    var scanIssues: [FileEntry] = []

    nonisolated static func usableCache(_ scan: ScanSession) -> Bool {
        scan.state == .completed && scan.statistics?.totalsFinalized != false
            && (scan.errors == 0 || scan.entries > Int64(scan.roots.count))
    }
    nonisolated static func recoveryGenerations(_ records: [ExecutionRecord]) -> Set<Int64> {
        Set(
            records.filter { ![.completed, .restored, .refused, .cancelled].contains($0.phase) }.map {
                $0.plan.generation
            })
    }
    nonisolated static func startupAvailability(_ roots: [FilePath]) -> String? {
        do {
            for root in roots {
                guard root.lossless else { return "Choose this location again to scan it." }
                let values = try root.url.resourceValues(forKeys: [.volumeIsLocalKey, .isMountTriggerKey])
                guard values.volumeIsLocal == true, values.isMountTrigger != true else {
                    return
                        "The last location is on a network or removable volume. Choose it to scan it again."
                }
                let entry = try Metadata.observe(root)
                guard entry.kind == .directory, !entry.cloud, entry.error == nil else {
                    return "The last location isn’t available. Choose a location to continue."
                }
                let fd = try Metadata.openDirectory(root)
                close(fd)
            }
            return nil
        } catch {
            return "The last location couldn’t be opened. Reconnect it or choose another location."
        }
    }

    func cancel() { cancellation.cancel() }
    func takeRequestedRoots() -> [FilePath]? {
        defer { requestedRoots = nil }
        return requestedRoots
    }
    func endScan() {
        scanning = false
        scanProgress = nil
    }
    #if DEBUG
        /// Render fixtures show a recorded progress event as if a scan were running.
        func showProgressPreview(_ progress: ScanProgress?) {
            scanProgress = progress
            scanning = true
        }
    #endif

    func chooseRoots() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Scan"
        panel.directoryURL = app.preferences.startupRoots.first?.url ?? URL(fileURLWithPath: NSHomeDirectory())
        if panel.runModal() == .OK { scan(panel.urls.map { FilePath($0) }) }
    }
    func openLocations(_ urls: [URL]) {
        let roots = urls.filter(\.isFileURL).map(FilePath.init)
        guard !roots.isEmpty else { return }
        if !startupReady {
            requestedRoots = roots
        } else {
            scan(roots)
        }
    }
    func browseCachedResults() {
        app.usingCachedResults = true
        showLocationChooser = false
        app.status = ""
    }

    func scan(_ roots: [FilePath]) {
        let app = app!
        guard !app.mutationInProgress else { return }
        let roots = normalizedRoots(roots)
        guard !roots.isEmpty else { return }
        if scanning {
            requestedRoots = roots
            cancellation.cancel()
            return
        }
        let fallback = app.sessions.first { Self.usableCache($0) }
        app.preferences.startupRoots = roots
        app.persist()
        app.invalidateEvidence()
        app.resetExplorer()
        app.workspace = .explorer
        showLocationChooser = false
        startupNotice = nil
        app.usingCachedResults = false
        scanning = true
        scanProgress = nil
        let options = ScanOptions(workers: app.preferences.scanWorkers)
        cancellation = Cancellation()
        let store = app.store
        let cancel = cancellation
        app.tasks.track { [self] in
            var completed: ScanSession?
            do {
                // Progress flows through a stream consumed until the scan returns, so no update can arrive late.
                let (updates, continuation) = AsyncStream.makeStream(
                    of: ScanProgress.self, bufferingPolicy: .bufferingNewest(1))
                let work = Task.detached {
                    defer { continuation.finish() }
                    return try FilesystemScanner(store: store).scan(
                        roots: roots, options: options, cancellation: cancel
                    ) { continuation.yield($0) }
                }
                for await progress in updates {
                    if let current = scanProgress, current.elapsed > progress.elapsed { continue }
                    app.session = progress.session
                    scanProgress = progress
                }
                let result = try await work.value
                completed = result
                app.session = result
                if Self.usableCache(result) {
                    // Unreadable items are shown in the status line; only a recovery note needs a banner.
                    startupNotice = result.recoveryNote
                    let retention = app.preferences.scanRetention
                    // Journals carry their own immutable reviewed manifests. Keep uncertain
                    // recovery generations; completed/restored receipts need no full index.
                    let executor = app.executor
                    scanProgress?.detail = "Finishing up…"
                    do {
                        try await Task.detached {
                            let references = Self.recoveryGenerations(try executor.records()).union([result.id])
                            try StorageModel.prune(store: store, keeping: retention, preserving: references)
                        }.value
                    } catch {
                        let notice =
                            "Older cached results could not be removed: "
                            + error.localizedDescription
                        startupNotice = [startupNotice, notice].compactMap { $0 }.joined(separator: " ")
                    }
                } else if let fallback {
                    app.session = fallback
                    app.usingCachedResults = true
                    startupNotice =
                        "Scan \(result.state == .cancelled ? "cancelled" : "incomplete"). Showing the previous scan from \(fallback.started.formatted(date: .abbreviated, time: .shortened))."
                } else {
                    startupNotice =
                        (result.state == .cancelled ? "Scan cancelled" : "The scan didn’t finish")
                        + ", so some sizes are incomplete. Rescan or choose another location."
                }
                app.status = ""
            } catch {
                app.session = fallback
                app.usingCachedResults = fallback != nil
                startupNotice = "Couldn’t scan this location: " + error.localizedDescription
                showLocationChooser = fallback == nil
            }
            app.sessions = (try? await Task.detached { try store.sessions() }.value) ?? app.sessions
            await app.scanFinished(completed)
        }
    }

    func reviewScanDetails() {
        guard let session = app.session, !scanning else { return }
        let store = app.store
        app.perform(
            "Loading scan details…", usesEvidence: false,
            work: { _ in try store.collectionIssues(generation: session.id) },
            completion: { issues in
                guard self.app.session?.id == session.id else { return }
                self.scanIssues = issues
                self.showScanIssues = true
            })
    }
}
