// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import BackupAudit
import Classification
import DirlumeCore
import FilesystemIndex
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Folder navigation, the paged entry table, filters, sort order, selection and the folder map.
@MainActor @Observable final class BrowserModel: AppFeature {
    @ObservationIgnored weak var app: AppModel!
    var navigation: [FileEntry] = []
    var entries: [FileEntry] = []
    var selected: Set<Int64> = []
    var directoryTotals: DirectoryTotals?
    var treemapEntries: [FileEntry] = []
    var treemapHasMore = false
    /// Largest children of the biggest folders in the map, keyed by folder ID, for a second map level.
    var treemapChildren: [Int64: [FileEntry]] = [:]
    /// Recognized kind (e.g. "Rust build output") of loaded rows, keyed by entry ID.
    var recognizedKinds: [Int64: String] = [:]
    var nextCursor: EntryCursor?
    private(set) var loadingMore = false
    /// A first-page load is in flight; appending to the rows it will replace would mix listings.
    @ObservationIgnored private var reloading = false
    /// Rows accumulate as the table scrolls; beyond this, filters narrow the listing instead.
    static let rowLimit = 5000
    var reachedRowLimit: Bool { nextCursor != nil && entries.count >= Self.rowLimit }
    var showInspector = true
    var showTreemap = true
    var sortOrder = [BrowserSort(key: .allocated, order: .reverse)]
    var search = ""
    var minimum = ""
    var fileExtension = ""
    var filesystem = ""
    var family = ""
    var policyFilter = ""
    var showHidden = true
    var largest = false
    var measure: ByteMeasure = .allocated
    var order: EntryOrder = .allocated
    @ObservationIgnored let queries = LatestTask()

    var currentDirectory: FileEntry? { navigation.last }
    var selectedEntries: [FileEntry] {
        let ids = Set(entries.map(\.id))
        return (entries + treemapEntries.filter { !ids.contains($0.id) }).filter { selected.contains($0.id) }
    }
    /// The entry the inspector describes: the lowest selected ID among table rows and map tiles.
    var primarySelection: FileEntry? {
        guard let id = selected.sorted().first else { return nil }
        return entries.first(where: { $0.id == id }) ?? treemapEntries.first(where: { $0.id == id })
    }
    var locationTitle: String {
        if let currentDirectory { return PathPresentation.abbreviated(currentDirectory.path) }
        return app.session?.roots.map { PathPresentation.abbreviated($0) }.joined(separator: ", ")
            ?? "Choose a location"
    }
    /// The scanned location's short name, shown as the first breadcrumb.
    var rootName: String {
        guard let roots = app.session?.roots, let first = roots.first else { return "Location" }
        if first.display == NSHomeDirectory() { return "Home" }
        let name = first.url.lastPathComponent
        let label = name.isEmpty || name == "/" ? "Macintosh HD" : name
        return roots.count > 1 ? label + " + \(roots.count - 1) more" : label
    }
    /// Full path(s) of the current folder, for tooltips and Copy Path.
    var currentPath: String {
        currentDirectory?.path.display ?? (app.session?.roots.map(\.display).joined(separator: "\n") ?? "")
    }
    /// Plain kind for a row: the recognized classification when known, otherwise a Finder-like type.
    func kindLabel(_ entry: FileEntry) -> String {
        if let recognized = recognizedKinds[entry.id] { return recognized }
        switch entry.kind {
        case .directory:
            if entry.package { return entry.name.hasSuffix(".app") ? "Application" : "Package" }
            return "Folder"
        case .symlink: return "Alias"
        case .file:
            let ext = (entry.name as NSString).pathExtension.lowercased()
            guard !ext.isEmpty else { return "Document" }
            if let cached = Self.typeNames[ext] { return cached }
            let name = UTType(filenameExtension: ext)?.localizedDescription?.capitalizedFirst ?? ext.uppercased() + " file"
            Self.typeNames[ext] = name
            return name
        default: return "Other"
        }
    }
    @ObservationIgnored private static var typeNames: [String: String] = [:]

    func reset() {
        reloading = false
        navigation = []
        selected = []
        entries = []
        directoryTotals = nil
        treemapEntries = []
        treemapHasMore = false
        treemapChildren = [:]
        recognizedKinds = [:]
        nextCursor = nil
        loadingMore = false
        queries.cancel()
    }
    /// Discards in-flight page loads; a newer load publishes instead.
    func cancelLoads() {
        queries.cancel()
        reloading = false
    }

    // MARK: Navigation

    func openSelectedFolder() {
        if let entry = selectedEntries.first(where: { $0.kind == .directory }) { enter(entry) }
    }
    func goUp() { if navigation.count > topLevel { back(to: navigation.count - 1) } }
    func enter(_ entry: FileEntry) {
        if entry.kind == .directory {
            navigation.append(entry)
            largest = false
            selected = []
            app.tasks.track { await self.load() }
        }
    }
    func back(to index: Int) {
        navigation = Array(navigation.prefix(index))
        selected = []
        app.tasks.track { await self.load() }
    }

    // MARK: Measures and filters

    func hasMeasure(_ entry: FileEntry) -> Bool {
        guard entry.kind == .file else { return entry.kind == .directory && app.totalsFinalized }
        return measure == .logical
            ? entry.logical != nil : measure == .allocated ? entry.allocated != nil : entry.dataFork != nil
    }
    func sizeLabel(_ entry: FileEntry) -> String {
        if entry.kind == .directory && !app.totalsFinalized { return "Pending" }
        guard hasMeasure(entry) else { return entry.kind == .file ? "Unknown" : "—" }
        let value = ByteCountFormatter.string(fromByteCount: entry.bytes(measure), countStyle: .file)
        return entry.kind == .directory && entry.unknownCount > 0 ? "≥ " + value : value
    }
    func fractionOfFolder(_ entry: FileEntry) -> Double? {
        guard app.totalsFinalized, hasMeasure(entry), let totals = directoryTotals else { return nil }
        let total = measure == .logical ? totals.logical : measure == .allocated ? totals.allocated : totals.data
        guard total > 0 else { return nil }
        return min(1, max(0, Double(entry.bytes(measure)) / Double(total)))
    }
    var minimumInvalid: Bool { !minimum.isEmpty && (try? ByteSize.parse(minimum)) == nil }
    var measureTitle: String {
        measure == .allocated ? "Size" : measure == .logical ? "Logical Size" : "Data Fork"
    }
    var measureOrder: EntryOrder { measure == .allocated ? .allocated : measure == .logical ? .logical : .dataFork }
    var filterLabels: [String] {
        var labels: [String] = []
        if !search.isEmpty { labels.append("Name contains “" + search + "”") }
        if !showHidden { labels.append("No hidden items") }
        if !minimum.isEmpty { labels.append("At least " + minimum) }
        if !fileExtension.isEmpty { labels.append("." + fileExtension) }
        if !filesystem.isEmpty { labels.append(filesystem.uppercased()) }
        if !family.isEmpty { labels.append("Recognized: " + family.capitalized) }
        if !policyFilter.isEmpty { labels.append("Backup: " + policyFilter) }
        return labels
    }
    /// Identifies the filter and sort state; views reload the page when it changes.
    var queryKey: String {
        "\(search)|\(minimum)|\(showHidden)|\(largest)|\(order)|\(sortOrder.first?.order == .forward)|\(measure)|\(fileExtension)|\(filesystem)|\(family)|\(policyFilter)"
    }
    func clearFilters() {
        search = ""
        minimum = ""
        fileExtension = ""
        filesystem = ""
        family = ""
        policyFilter = ""
        showHidden = true
    }
    var treemapTotal: Int64 {
        guard let directoryTotals else { return 0 }
        return measure == .allocated
            ? directoryTotals.allocated : measure == .logical ? directoryTotals.logical : directoryTotals.data
    }

    // MARK: Paging

    func query() -> EntryQuery? {
        guard let session = app.session else { return nil }
        var q = EntryQuery(generation: session.id, parentID: currentDirectory?.id)
        q.largest = largest
        q.scope = largest ? currentDirectory?.path : nil
        q.search = search
        q.showHidden = showHidden
        if !minimum.isEmpty {
            guard let value = try? ByteSize.parse(minimum) else { return nil }
            q.minimumBytes = value
        }
        q.fileExtension = fileExtension
        q.filesystem = filesystem
        q.classification = family
        q.classificationKind = app.preferences.classificationKind
        q.policy = policyFilter
        q.order = order
        q.reversed = sortOrder.first.map { $0.order != ($0.key == .name ? .forward : .reverse) } ?? false
        return q
    }
    /// Appends the next page when the last loaded row appears, up to `rowLimit` rows.
    func loadMore() async {
        guard !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        // Wait for a replacing first-page load so the appended page continues the new listing.
        for _ in 0..<500 where reloading {
            try? await Task.sleep(for: .milliseconds(10))
            if Task.isCancelled { return }
        }
        guard nextCursor != nil, !reloading, entries.count < Self.rowLimit else { return }
        await load(more: true)
    }
    /// Loads the first or next page, recognized kinds and the unfiltered folder map; superseded loads never publish.
    func load(more: Bool = false) async {
        guard var q = query() else {
            if minimumInvalid {
                entries = []
                nextCursor = nil
                selected = []
                app.inspector.inspected = nil
            }
            return
        }
        if more {
            guard let nextCursor else { return }
            q.cursor = nextCursor
        } else {
            reloading = true
        }
        let store = app.store
        let query = q
        let finalized = app.totalsFinalized
        let directoryID = currentDirectory?.id
        let classificationKind = app.preferences.classificationKind
        let mapMeasure = measure
        var mapQuery = EntryQuery(generation: q.generation, parentID: directoryID)
        mapQuery.order = measure == .logical ? .logical : measure == .allocated ? .allocated : .dataFork
        let mapRequest = mapQuery
        // Set only by a publish that is still current, so a superseded load cannot navigate.
        var openRoot: FileEntry?
        await queries.run(
            detached: { () throws -> (EntryPage, [Int64: String], DirectoryTotals?, EntryPage?, [Int64: [FileEntry]]) in
                let page = try store.page(query)
                var kinds: [Int64: String] = [:]
                for entry in page.entries where entry.kind == .directory {
                    if let classes = try store.analysis(
                        [ClassificationEvidence].self, generation: query.generation, entry: entry.id,
                        kind: classificationKind), let first = classes.first
                    {
                        kinds[entry.id] = first.friendlyTitle
                    }
                }
                guard !more, finalized else { return (page, kinds, nil, nil, [:]) }
                let totals = try store.totals(generation: query.generation, directoryID: directoryID)
                let map = try store.page(mapRequest)
                // Second map level: a short child page for each of the few folders large enough to show it.
                var children: [Int64: [FileEntry]] = [:]
                let total = max(1, mapMeasure == .logical ? totals.logical : mapMeasure == .allocated ? totals.allocated : totals.data)
                for folder in map.entries.prefix(8)
                where folder.kind == .directory && folder.bytes(mapMeasure) * 20 >= total {
                    var childQuery = EntryQuery(generation: query.generation, parentID: folder.id)
                    childQuery.order = mapRequest.order
                    childQuery.limit = 40
                    children[folder.id] = try store.page(childQuery).entries
                }
                return (page, kinds, totals, map, children)
            },
            publish: { result in
                if !more { self.reloading = false }
                switch result {
                case .success(let result):
                    if more {
                        let known = Set(self.entries.map(\.id))
                        self.entries += result.0.entries.filter { !known.contains($0.id) }
                        self.recognizedKinds.merge(result.1) { $1 }
                    } else {
                        self.entries = result.0.entries
                        self.recognizedKinds = result.1
                        self.selected.formIntersection(Set(self.entries.map(\.id)))
                        if self.selected.isEmpty { self.app.inspector.inspected = nil }
                        self.directoryTotals = result.2
                        self.treemapEntries = result.3?.entries ?? []
                        self.treemapHasMore = result.3?.next != nil
                        self.treemapChildren = result.4
                    }
                    self.nextCursor = result.0.next
                    // A single scanned folder opens directly instead of listing itself as the only row.
                    if !more, self.navigation.isEmpty, self.app.session?.roots.count == 1, query.search.isEmpty,
                        !query.largest, self.entries.count == 1, let root = self.entries.first,
                        root.kind == .directory, root.parentID == nil
                    {
                        openRoot = root
                    }
                case .failure(let error): self.app.error = error.localizedDescription
                }
            }
        ).value
        if let root = openRoot, navigation.isEmpty {
            navigation = [root]
            selected = []
            await load()
        }
    }
    /// The first folder the user can go up to: the single scanned folder, or the list of scanned locations.
    var topLevel: Int { app.session?.roots.count == 1 ? 1 : 0 }
}

extension String {
    /// "ZIP archive" stays as is; "plain text document" becomes "Plain text document".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
