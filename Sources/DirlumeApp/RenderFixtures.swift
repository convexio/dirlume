// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#if DEBUG
    import ActionPlanning
    import AppKit
    import BackupAudit
    import Classification
    import DirlumeCore
    import FilesystemIndex
    import Recommendations
    import SwiftUI

    /// Debug-only render options: `Dirlume --render-fixture <output.png> [--<variant>-preview …]`.
    ///
    /// Each render scans an owned temporary fixture into a separate support directory, prepares the requested
    /// state and draws one view into a PNG without screen capture or Accessibility permissions.
    struct FixtureOptions {
        var output: URL
        // Fixture content and model state
        var maven = false
        var managedCache = false
        var managedCacheInspector = false
        var diagnostic = false
        var homebrew = false
        var homebrewReview = false
        var spotlight = false
        var spotlightReview = false
        var spotlightInspector = false
        var longPath = false
        var duplicates = false
        var scanProgress = false
        var finalizingProgress = false
        var denseProgress = false
        var map = false
        var scanWarning = false
        var scanIssues = false
        var filtered = false
        var startup = false
        var cached = false
        var backups = false
        var activity = false
        // Rendered view and window
        var settings = false
        var plan = false
        var filters = false
        var storage = false
        var minimumSize = false
        var narrow = false
        var dark = false
        var suggestions = false
        var nestedMap = false
        /// Sheets and popovers render at their own fitting size instead of the window size.
        var sheet: Bool { scanIssues || homebrewReview || spotlightReview || settings || plan || filters || storage }

        init?(arguments: [String]) {
            guard let index = arguments.firstIndex(of: "--render-fixture"), arguments.count > index + 1 else {
                return nil
            }
            output = URL(fileURLWithPath: arguments[index + 1])
            let flags = Set(arguments)
            func has(_ name: String) -> Bool { flags.contains("--" + name) }
            maven = has("maven-inspector-preview")
            managedCacheInspector = has("managed-cache-inspector-preview")
            managedCache = has("managed-cache-preview") || managedCacheInspector
            diagnostic = has("diagnostic-preview")
            homebrewReview = has("homebrew-review-preview")
            homebrew = has("homebrew-preview") || homebrewReview
            spotlightReview = has("spotlight-review-preview")
            spotlightInspector = has("spotlight-inspector-preview")
            suggestions = has("suggestions-preview")
            nestedMap = has("nested-map-preview")
            spotlight = has("spotlight-preview") || spotlightReview || spotlightInspector || suggestions
            longPath = has("long-path-preview")
            duplicates = has("duplicates-preview")
            finalizingProgress = has("finalizing-progress")
            scanProgress = has("scan-progress") || finalizingProgress
            denseProgress = has("dense-progress-preview")
            map = has("map-preview")
            scanIssues = has("scan-issues-preview")
            scanWarning = has("scan-warning-preview") || scanIssues
            filtered = has("filtered-preview")
            startup = has("startup-preview")
            cached = has("cached-preview")
            backups = has("backups-preview")
            activity = has("activity-preview")
            settings = has("settings-preview")
            plan = has("plan-preview")
            filters = has("filters-preview")
            storage = has("storage-preview")
            minimumSize = has("minimum-preview")
            narrow = has("narrow-preview")
            dark = has("dark-preview")
        }
        var size: CGSize {
            minimumSize
                ? CGSize(width: 1000, height: 680)
                : narrow ? CGSize(width: 1050, height: 740) : CGSize(width: 1280, height: 820)
        }
    }

    @MainActor enum RenderFixture {
        static func render(_ options: FixtureOptions) async {
            do {
                // Spotlight fixtures live below the working directory; others below /private/tmp.
                let base = options.spotlight ? FileManager.default.currentDirectoryPath : "/private/tmp"
                let root = URL(fileURLWithPath: base).appendingPathComponent("Dirlume-UI-" + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: root) }
                let data = root.appendingPathComponent(
                    options.longPath
                        ? "Studio projects and reference recordings/Current album - arrangements and working sessions/Exports for external collaborators and review/Build outputs from the latest recording session"
                        : "Studio")
                try createContent(data, options)
                let content = try await prepare(
                    model: AppModel(support: root.appendingPathComponent("State")), data: data, root: root,
                    options: options)
                try await draw(content, options: options)
            } catch { fputs("UI render failed: \(error.localizedDescription)\n", stderr) }
        }

        private static func createContent(_ data: URL, _ options: FixtureOptions) throws {
            let files = FileManager.default
            try files.createDirectory(at: data.appendingPathComponent("Projects"), withIntermediateDirectories: true)
            try files.createDirectory(at: data.appendingPathComponent("Media"), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 240000).write(to: data.appendingPathComponent("Projects/working-notes.md"))
            try Data(repeating: 2, count: 720000).write(to: data.appendingPathComponent("Media/session.wav"))
            try Data(repeating: 3, count: 120000).write(to: data.appendingPathComponent("Archive.zip"))
            if options.maven {
                let folder = data.appendingPathComponent("Maven repository/org/example/local/1")
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("<project><modelVersion>4.0.0</modelVersion></project>".utf8).write(
                    to: folder.appendingPathComponent("local.pom"))
            }
            if options.managedCache {
                let uv = data.appendingPathComponent("uv shared cache")
                for relative in ["archive-v0", "wheels-v7/pypi"] {
                    try files.createDirectory(
                        at: uv.appendingPathComponent(relative), withIntermediateDirectories: true)
                }
                try Data("Signature: 8a477f597d28d172789f06886806bc55".utf8).write(
                    to: uv.appendingPathComponent("CACHEDIR.TAG"))
                try Data().write(to: uv.appendingPathComponent(".lock"))
                let browser = data.appendingPathComponent(
                    "Playwright browsers/chromium-1234/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
                )
                try files.createDirectory(at: browser.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.createDirectory(
                    at: data.appendingPathComponent("Playwright browsers/.links"), withIntermediateDirectories: true)
                try Data().write(
                    to: data.appendingPathComponent("Playwright browsers/chromium-1234/INSTALLATION_COMPLETE"))
                var header = Data(repeating: 0, count: 32)
                header.replaceSubrange(0..<8, with: [0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1])
                header[12] = 2
                try header.write(to: browser)
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: browser.path)
            }
            if options.diagnostic {
                try Data("[project]\nname='owned-fixture'".utf8).write(to: data.appendingPathComponent("pyproject.toml"))
                let cache = data.appendingPathComponent(".ruff_cache")
                try files.createDirectory(at: cache, withIntermediateDirectories: true)
                try Data("unverified tag".utf8).write(to: cache.appendingPathComponent("CACHEDIR.TAG"))
            }
            if options.homebrew {
                let downloads = data.appendingPathComponent("Homebrew/downloads")
                try files.createDirectory(at: downloads, withIntermediateDirectories: true)
                try Data(repeating: 6, count: 200000).write(
                    to: downloads.appendingPathComponent(
                        String(repeating: "a", count: 64) + "--fixture--1.0.bottle.tar.gz"))
            }
            if options.duplicates {
                for name in [
                    "Projects/Reference mix - first arrangement and review.wav",
                    "Media/Reference mix - duplicate sent to collaborators.wav",
                ] {
                    try Data(repeating: 5, count: 65536).write(to: data.appendingPathComponent(name))
                }
            }
            if options.spotlight {
                try Data("[package]\nname = \"spotlight-preview\"\nversion = \"0.1.0\"\n".utf8)
                    .write(to: data.appendingPathComponent("Cargo.toml"))
                let target = data.appendingPathComponent("target")
                try files.createDirectory(at: target, withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: target.appendingPathComponent(".rustc_info.json"))
                for shard in 0..<4 {
                    let folder = target.appendingPathComponent("debug/shard-\(shard)")
                    try files.createDirectory(at: folder, withIntermediateDirectories: true)
                    for file in 0..<300 { try Data().write(to: folder.appendingPathComponent("object-\(file).rlib")) }
                }
            }
            if options.nestedMap {
                let layout: [(String, [Int])] = [
                    ("Photos", [900, 640, 410, 300, 220, 150, 90]), ("Video exports", [1400, 700, 260]),
                    ("Code", [380, 240, 160, 120, 60, 30]), ("Downloads", [300, 180, 90, 40]),
                ]
                for (folder, sizes) in layout {
                    let directory = data.appendingPathComponent(folder)
                    try files.createDirectory(at: directory, withIntermediateDirectories: true)
                    for (index, kilobytes) in sizes.enumerated() {
                        try Data(repeating: 9, count: kilobytes * 1024).write(
                            to: directory.appendingPathComponent("\(folder) item \(index + 1).bin"))
                    }
                }
            }
            if options.suggestions {
                try Data(repeating: 7, count: 2_400_000).write(
                    to: data.appendingPathComponent("target/debug/shard-0/app-binary"))
                let web = data.appendingPathComponent("Website")
                try files.createDirectory(at: web.appendingPathComponent("node_modules/left-pad"), withIntermediateDirectories: true)
                try Data("{\"name\":\"website\",\"dependencies\":{\"left-pad\":\"1.0.0\"}}".utf8)
                    .write(to: web.appendingPathComponent("package.json"))
                try Data("{\"lockfileVersion\":3}".utf8).write(to: web.appendingPathComponent("package-lock.json"))
                try Data(repeating: 8, count: 900_000).write(
                    to: web.appendingPathComponent("node_modules/left-pad/index.js"))
                try Data("{\"name\":\"left-pad\"}".utf8).write(
                    to: web.appendingPathComponent("node_modules/left-pad/package.json"))
            }
            if options.scanProgress {
                let longFolder = data.appendingPathComponent(
                    "Projects/" + String(repeating: "Long project name ", count: 7)
                )
                .appendingPathComponent(String(repeating: "Nested dependency directory ", count: 5))
                try files.createDirectory(at: longFolder, withIntermediateDirectories: true)
                try Data("owned progress fixture".utf8).write(to: longFolder.appendingPathComponent("index.js"))
            }
            if options.map {
                let folder = data.appendingPathComponent("Many items")
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                for n in 0..<400 {
                    try Data(repeating: 1, count: 1024).write(to: folder.appendingPathComponent("File-\(n).txt"))
                }
            }
        }

        private static func waitForWork(_ m: AppModel) async throws {
            while m.working { try await Task.sleep(for: .milliseconds(10)) }
        }

        /// Scans the fixture, drives the model into the requested state and returns the view to draw.
        private static func prepare(model m: AppModel, data: URL, root: URL, options: FixtureOptions) async throws
            -> AnyView
        {
            func entry(_ relative: String, generation: Int64) throws -> FileEntry? {
                try m.store.entry(path: FilePath(data.appendingPathComponent(relative)), generation: generation)
            }
            func binding(_ relative: String, family: String, provenance: String, rule: String) -> CacheBinding {
                .init(
                    root: FilePath(data.appendingPathComponent(relative)), family: family, provenance: provenance,
                    ruleID: rule)
            }
            if options.managedCache {
                m.preferences.bindings = [
                    binding("uv shared cache", family: "uv", provenance: "Owned render fixture", rule: "uv.cache"),
                    binding(
                        "Playwright browsers", family: "playwright", provenance: "Owned render fixture",
                        rule: "playwright.browsers"),
                ]
            }
            if options.maven {
                m.preferences.bindings = [
                    binding(
                        "Maven repository", family: "maven", provenance: "Owned mixed repository fixture",
                        rule: "maven.repository")
                ]
            }
            if options.homebrew {
                m.preferences.bindings = [
                    binding(
                        "Homebrew/downloads", family: "homebrew", provenance: "Owned render fixture",
                        rule: Recommendation.homebrewDownloadsRule)
                ]
            }
            m.scanner.startupHasRun = true
            m.scanner.startupReady = true
            let events = FixtureScanEvents()
            let scan = try FilesystemScanner(store: m.store).scan(
                roots: [FilePath(data)], options: ScanOptions(progressInterval: 0)
            ) { events.append($0) }
            m.session = scan
            m.sessions = [scan]
            let browser = m.browser
            await browser.load()
            browser.selected = Set(browser.entries.prefix(1).map(\.id))
            if options.maven, let maven = try entry("Maven repository", generation: scan.id) {
                browser.selected = [maven.id]
            }
            await m.inspectSelection()
            if options.scanWarning {
                for (name, reason) in [("Projects", "Changed during enumeration"), ("Media", "Unavailable at scan time")] {
                    if let marked = try entry(name, generation: scan.id) { try m.store.setError(id: marked.id, reason) }
                }
                var displayed = scan
                displayed.errors = 2
                displayed.performance = ScanPerformance(
                    checkpointCount: 1, checkpointBytes: 166_001_092,
                    checkpointSeconds: 0.077, enumerationSeconds: 75, aggregationSeconds: 2,
                    indexSeconds: 8, persistenceSeconds: 1)
                m.session = displayed
                m.scanner.scanIssues = try m.store.collectionIssues(generation: scan.id)
                await browser.load()
            }
            if options.managedCache {
                m.suggestions.classifyAll()
                try await waitForWork(m)
                guard m.suggestions.findings.filter(\.isToolMaintenance).count == 2 else {
                    throw DirlumeError.message("Owned managed-cache fixtures did not produce maintenance guidance")
                }
                if options.managedCacheInspector, let uv = try entry("uv shared cache", generation: scan.id) {
                    browser.selected = [uv.id]
                    await m.inspectSelection()
                } else {
                    m.workspace = .recommendations
                }
            }
            if options.diagnostic, let ruff = try entry(".ruff_cache", generation: scan.id) {
                browser.selected = [ruff.id]
                await m.inspectSelection()
            }
            if options.spotlight {
                m.suggestions.classifyAll()
                try await waitForWork(m)
                guard let finding = m.suggestions.spotlightFindings().first else {
                    throw DirlumeError.message("Owned fixture did not produce a Spotlight suggestion")
                }
                if options.spotlightReview {
                    m.suggestions.reviewSpotlight(finding)
                    try await waitForWork(m)
                    guard m.suggestions.pendingSpotlightReview != nil else {
                        throw DirlumeError.message("Owned Spotlight review did not open")
                    }
                } else if options.spotlightInspector {
                    browser.selected = [finding.entryID]
                    await m.inspectSelection()
                } else if options.suggestions {
                    guard !m.suggestions.cleanupFindings.isEmpty else {
                        throw DirlumeError.message("Owned fixture did not produce cleanup suggestions")
                    }
                    m.workspace = .recommendations
                } else {
                    m.workspace = .recommendations
                }
            }
            if options.homebrew {
                m.suggestions.classifyAll()
                try await waitForWork(m)
                guard let finding = m.suggestions.findings.first(where: \.isHomebrewDownloads) else {
                    throw DirlumeError.message("Owned Homebrew fixture did not produce a suggestion")
                }
                m.workspace = .recommendations
                if options.homebrewReview {
                    m.suggestions.reviewHomebrew(finding)
                    try await waitForWork(m)
                }
            }
            if options.scanProgress {
                var event =
                    options.finalizingProgress
                    ? events.values.last(where: { $0.phase == .finalizing })
                    : events.values.filter { $0.phase == .scanning && $0.session.entries > 0 }.max(by: {
                        $0.current.bytes.count < $1.current.bytes.count
                    })
                if let longest = event?.activePaths.max(by: { $0.bytes.count < $1.bytes.count }) {
                    event?.current = longest
                }
                m.scanner.showProgressPreview(event)
                m.session = event?.session ?? scan
                browser.directoryTotals = nil
            }
            if options.map, let folder = try entry("Many items", generation: scan.id) {
                browser.navigation.append(folder)
                await browser.load()
            }
            if options.filtered {
                browser.search = "no matching file"
                await browser.load()
            }
            if options.startup {
                m.session = nil
                m.scanner.showLocationChooser = true
            }
            if options.cached {
                m.usingCachedResults = true
                m.scanner.startupNotice =
                    "Scan cancelled. Showing the previous scan from \(scan.started.formatted(date: .abbreviated, time: .shortened))."
            }
            if options.duplicates {
                m.duplicates.analyze()
                try await waitForWork(m)
            }
            if options.backups {
                m.preferences.protectedRoots = [FilePath(data.appendingPathComponent("Projects"))]
                m.workspace = .protection
            }
            if options.activity { m.workspace = .activity }
            if options.denseProgress, var progress = m.scanner.scanProgress {
                var totals = progress.session.statistics ?? ScanStatistics()
                totals.files = 123_456_789
                totals.directories = 1_234_567
                totals.allocatedBytes = 123_456_789_012_345
                totals.otherItems = 12345
                totals.filesystemBoundaries = 12
                totals.unmeasuredFiles = 32768
                totals.cloudItems = 54321
                progress.session.statistics = totals
                progress.session.errors = 4567
                m.scanner.scanProgress = progress
            }
            m.storage.info = try m.store.storage()

            if options.scanIssues {
                return AnyView(ScanIssuesView(session: m.session, issues: m.scanner.scanIssues, expandTiming: true))
            }
            if options.homebrewReview, let context = m.suggestions.pendingHomebrewReview {
                let executable = root.appendingPathComponent("owned-brew")
                let sample =
                    (0..<35).map { "Would remove: owned cached download \($0) (12 MB)" }.joined(separator: "\n")
                    + "\nThis synthetic preview would free approximately 420 MB.\n"
                try Data(("#!/bin/sh\n/usr/bin/printf '%s' " + HomebrewCleanup.quote(sample) + "\n").utf8).write(
                    to: executable)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
                let preview = try HomebrewCleanup.preview(executable: FilePath(executable), cache: context.cache)
                return AnyView(HomebrewCleanupReviewView(model: m, context: context, initialPreview: preview))
            }
            if options.spotlightReview, let context = m.suggestions.pendingSpotlightReview {
                return AnyView(SpotlightReviewView(model: m, context: context))
            }
            if options.settings { return AnyView(AppSettingsView(model: m)) }
            if options.plan, let archive = try entry("Archive.zip", generation: scan.id) {
                let plan = try PlanBuilder(protectedRoots: []).trash(entries: [archive], generation: scan.id)
                return AnyView(PlanReviewView(model: m, plan: plan))
            }
            if options.filters { return AnyView(BrowserFilters(browser: browser).padding(24).frame(width: 350)) }
            if options.storage { return AnyView(StorageView(model: m)) }
            return AnyView(RootView(model: m))
        }

        private static func draw(_ content: AnyView, options: FixtureOptions) async throws {
            var width = options.size.width
            var height = options.size.height
            if options.sheet {
                let probe = NSHostingView(rootView: content.environment(\.colorScheme, options.dark ? .dark : .light))
                let fitting = probe.fittingSize
                width = fitting.width > 0 ? min(width, fitting.width) : width
                height = fitting.height > 0 ? min(height, fitting.height) : height
            }
            if options.dark { NSApp.appearance = NSAppearance(named: .darkAqua) }
            let view = content.frame(width: width, height: height)
                .environment(\.colorScheme, options.dark ? .dark : .light)
                .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: options.dark ? .darkAqua : .aqua)
            host.frame = NSRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(
                contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = host.appearance
            window.contentView = host
            window.orderBack(nil)
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw DirlumeError.message("Owned-view bitmap unavailable")
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            // cacheDisplay leaves some owned-view backing pixels transparent. Composite
            // onto the same window background used by the application, preserving text.
            let composite = NSImage(size: host.bounds.size)
            composite.lockFocus()
            NSColor.windowBackgroundColor.setFill()
            host.bounds.fill()
            bitmap.draw(in: host.bounds)
            composite.unlockFocus()
            guard let tiff = composite.tiffRepresentation, let flattened = NSBitmapImageRep(data: tiff),
                let png = flattened.representation(using: .png, properties: [:])
            else { throw DirlumeError.message("Owned-view render failed") }
            window.orderOut(nil)
            try png.write(to: options.output)
        }
    }

    private final class FixtureScanEvents: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [ScanProgress] = []
        func append(_ value: ScanProgress) { lock.withLock { events.append(value) } }
        var values: [ScanProgress] { lock.withLock { events } }
    }
#endif
