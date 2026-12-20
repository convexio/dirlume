// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Testing

@testable import DirlumeApp

@MainActor @Test func firstLaunchOffersHomeAndAChosenLocationRefreshesOncePerLaunch() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file", "content")
    let support = f.root.appendingPathComponent("state")
    let first = try AppModel(support: support)
    await first.start()
    #expect(first.scanner.showLocationChooser && !first.scanner.scanning)
    #expect(try first.store.sessions().isEmpty)
    first.scanner.scan([root])
    try await waitForWork(first)
    let initial = try #require(first.session)
    #expect(first.preferences.startupRoots == [root])
    #expect(!first.usingCachedResults)
    await first.start()
    #expect(first.session?.id == initial.id)
    let second = try AppModel(support: support)
    async let a: Void = second.start()
    async let b: Void = second.start()
    _ = await (a, b)
    try await waitForWork(second)
    let refreshed = try #require(second.session)
    #expect(refreshed.id > initial.id)
    #expect(try second.store.sessions().map(\.id) == [refreshed.id])
    #expect(second.preferences.rescanOnLaunch)
    #expect(!second.scanner.showLocationChooser)
}

@MainActor @Test func disabledStartupAndUnavailableLocationsExposeDatedReadOnlyCache() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let file = try f.file("data/file", "content")
    let support = f.root.appendingPathComponent("state")
    let saved = try AppModel(support: support)
    let scan = try FilesystemScanner(store: saved.store).scan(roots: [root])
    saved.preferences.startupRoots = [root]
    saved.preferences.rescanOnLaunch = false
    saved.persist()
    let disabled = try AppModel(support: support)
    await disabled.start()
    #expect(disabled.scanner.showLocationChooser && disabled.usingCachedResults && !disabled.scanner.scanning)
    #expect(disabled.session?.id == scan.id)
    disabled.scanner.browseCachedResults()
    let observed = try #require(try disabled.store.entry(path: file, generation: scan.id))
    disabled.activity.planTrash([observed])
    #expect(disabled.activity.pendingPlan == nil)
    #expect(disabled.error != nil)
    disabled.error = nil
    disabled.preferences.rescanOnLaunch = true
    disabled.preferences.startupRoots = [f.path("missing")]
    disabled.persist()
    let missing = try AppModel(support: support)
    await missing.start()
    #expect(missing.scanner.showLocationChooser && missing.usingCachedResults)
    #expect(missing.scanner.startupNotice != nil && missing.error == nil)
    #expect(try missing.store.sessions().count == 1)
}

@MainActor @Test func cancelledAndFailedRefreshesPreserveTheLastCompletedScanAndPins() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file", "content")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    let pinned = try FilesystemScanner(store: model.store).scan(roots: [root])
    try model.store.setPinned(generation: pinned.id, pinned: true)
    let prior = try FilesystemScanner(store: model.store).scan(roots: [root])
    model.sessions = try model.store.sessions()
    model.session = prior
    model.scanner.scan([root])
    model.scanner.cancel()
    try await waitForWork(model)
    #expect(model.session?.id == prior.id && model.usingCachedResults)
    #expect(model.scanner.startupNotice?.contains("cancelled") == true)
    #expect(try model.store.sessions().contains { $0.id == prior.id })
    model.scanner.scan([f.path("missing")])
    try await waitForWork(model)
    #expect(model.session?.id == prior.id && model.usingCachedResults)
    model.scanner.scan([root])
    try await waitForWork(model)
    let completed = try #require(model.session)
    #expect(completed.id != prior.id && !model.usingCachedResults)
    #expect(Set(try model.store.sessions().map(\.id)) == Set([pinned.id, completed.id]))
}

@MainActor @Test func explicitFolderOpeningOverridesRememberedStartupAndCanSwitchAnActiveScan() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let first = try f.directory("first")
    let second = try f.directory("second")
    try f.file("first/a")
    try f.file("second/b")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.preferences.startupRoots = [f.path("unavailable")]
    model.scanner.openLocations([second.url])
    await model.start()
    try await waitForWork(model)
    #expect(model.session?.roots == [second])
    model.scanner.scan([first])
    model.scanner.openLocations([second.url])
    // The first scan cancels and then starts the queued explicit location.
    await model.settle()
    #expect(!model.scanner.scanning && model.session?.roots == [second])
    #expect(model.error == nil)
}

@MainActor @Test func successfulScansGenerateSuggestionsWithoutStartingContentHashing() async throws {
    let f = try SpotlightFixture(files: 1001)
    defer { f.clean() }
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.scanner.scan([FilePath(f.root.appendingPathComponent("project"))])
    await model.settle()
    #expect(model.suggestions.spotlightFindings().count == 1)
    #expect(model.duplicates.result == nil)
    #expect(model.error == nil)
}

@MainActor @Test func folderMapIsStableAcrossTablePagesFiltersAndLargestModeAndOtherAreaReconciles() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    for n in 0..<450 { try f.file("data/item-\(n)", String(repeating: "x", count: n + 1)) }
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.session = try FilesystemScanner(store: model.store).scan(roots: [root])
    model.browser.navigation = [try #require(try model.store.entry(path: root, generation: model.session!.id))]
    model.browser.measure = .logical
    model.browser.order = .logical
    model.browser.sortOrder = [BrowserSort(key: .logical, order: .reverse)]
    await model.browser.load()
    let first = model.browser.treemapEntries.map(\.id)
    let total = model.browser.treemapTotal
    #expect(first.count == 200 && model.browser.treemapHasMore)
    let other = total - model.browser.treemapEntries.reduce(0) { $0 + $1.bytes(.logical) }
    let tiles = TreemapLayout.layout(
        model.browser.treemapEntries, measure: .logical, size: CGSize(width: 800, height: 300), otherBytes: other)
    // Top-level tiles partition the folder; tiles too small to see are folded into "Other items".
    let topLevel = tiles.filter { $0.depth == 0 }
    #expect(other > 0 && topLevel.contains { $0.id == -1 && $0.weight >= other })
    #expect(topLevel.reduce(0) { $0 + $1.weight } == total)
    let area = topLevel.reduce(CGFloat(0)) { $0 + $1.rect.width * $1.rect.height }
    #expect(abs(area - 800 * 300) < 1)
    // Scrolling appends the next keyset page without disturbing the folder map.
    await model.browser.loadMore()
    #expect(model.browser.treemapEntries.map(\.id) == first)
    #expect(model.browser.entries.count == 400 && Set(model.browser.entries.map(\.id)).count == 400)
    #expect(Set(model.browser.entries.suffix(200).map(\.id)).isDisjoint(with: first))
    model.browser.selected = [first[0]]
    model.browser.search = "no-match"
    model.browser.largest = true
    await model.browser.load()
    #expect(model.browser.entries.isEmpty && model.browser.treemapEntries.map(\.id) == first)
    #expect(model.browser.selectedEntries.isEmpty)
    #expect(model.browser.treemapTotal == total)
    model.browser.clearFilters()
    #expect(model.browser.filterLabels.isEmpty)
}

@Test func reversedSortPagingMatchesBothCollectorsAndRefusesOtherDirectionCursors() throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    for n in 0..<83 { try f.file("data/name-\(n)", String(repeating: "x", count: (n % 9) * 13)) }
    let store = try f.store()
    let scans = try [false, true].map { native in
        try FilesystemScanner(store: store).scan(roots: [root], options: ScanOptions(preferNativeBulk: native))
    }
    for order in EntryOrder.allCases {
        var paths: [[FilePath]] = []
        for scan in scans {
            let parent = try #require(try store.entry(path: root, generation: scan.id))
            var query = EntryQuery(generation: scan.id, parentID: parent.id)
            query.order = order
            query.reversed = true
            query.limit = 11
            var entries: [FileEntry] = []
            repeat {
                let page = try store.page(query)
                entries += page.entries
                query.cursor = page.next
            } while query.cursor != nil
            #expect(entries.count == 83 && Set(entries.map(\.id)).count == 83)
            let comparator = BrowserSort(key: order, order: order == .name ? .reverse : .forward)
            for pair in zip(entries, entries.dropFirst()) {
                #expect(comparator.compare(pair.0, pair.1) != .orderedDescending)
            }
            paths.append(entries.map(\.path))
            query.cursor = try store.page(query).next
            query.reversed = false
            #expect(throws: DirlumeError.self) { _ = try store.page(query) }
        }
        // Inode/entry IDs can break equal-size ties differently across collectors.
        #expect(Set(paths[0]) == Set(paths[1]))
    }
}

@MainActor @Test(.enabled(if: hasTrashReadAccess)) func completedTrashCanRestoreAfterItsScanIsPrunedAndUncertainRecoveryStaysPreserved() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    let file = try f.file("data/owned", "content to restore")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    let store = model.store
    let scan = try FilesystemScanner(store: store).scan(roots: [root])
    let observed = try #require(try store.entry(path: file, generation: scan.id))
    let plan = try PlanBuilder(protectedRoots: []).trash(entries: [observed], generation: scan.id)
    let executor = model.executor
    let done = try #require(try executor.execute(plan, reviewDigest: plan.reviewDigest).first)
    #expect(done.phase == .completed)
    #expect(ScanController.recoveryGenerations([done]).isEmpty)
    model.session = try FilesystemScanner(store: store).scan(roots: [root])
    try store.pruneGenerations(keeping: 1, preserving: ScanController.recoveryGenerations([done]))
    #expect(try store.sessions().allSatisfy { $0.id != scan.id })
    model.activity.restore(done)
    try await waitForWork(model)
    let reopened = try ActionExecutor(journalRoot: executor.journalRoot)
    #expect(try reopened.records().first?.phase == .restored)
    #expect(model.session?.state == .stale)
    #expect(try String(contentsOf: file.url, encoding: .utf8) == "content to restore")
    var uncertain = done
    uncertain.phase = .outcomeUnknown
    #expect(ScanController.recoveryGenerations([uncertain]) == [scan.id])
}

@MainActor @Test func startupAndDisplayPreferencesPreserveEvidenceWhileBackupChangesInvalidateIt() throws {
    let f = try Fixture()
    defer { f.clean() }
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    let revision = model.evidenceEpoch
    model.preferences.rescanOnLaunch = false
    model.preferences.scanWorkers = 12
    model.preferences.scanRetention = 1
    #expect(model.evidenceEpoch == revision)
    model.preferences.bindings.append(.init(root: f.path("cache"), family: "chrome", provenance: "fixture"))
    #expect(model.evidenceEpoch != revision)
}

@MainActor @Test func invalidSizeFiltersNeverSilentlyExposeUnfilteredRows() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try f.directory("data")
    try f.file("data/file", "content")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.session = try FilesystemScanner(store: model.store).scan(roots: [root])
    await model.browser.load()
    #expect(!model.browser.entries.isEmpty)
    let map = model.browser.treemapEntries.map(\.id)
    model.browser.minimum = "not a size"
    await model.browser.load()
    #expect(model.browser.minimumInvalid && model.browser.entries.isEmpty)
    #expect(model.browser.treemapEntries.map(\.id) == map)
    model.browser.clearFilters()
    await model.browser.load()
    #expect(!model.browser.minimumInvalid && !model.browser.entries.isEmpty)
}
