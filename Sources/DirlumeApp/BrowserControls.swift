// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import FilesystemIndex
import Foundation
import SwiftUI

struct BrowserSort: SortComparator, Sendable {
    var key: EntryOrder
    var order: SortOrder
    func compare(_ lhs: FileEntry, _ rhs: FileEntry) -> ComparisonResult {
        let result: ComparisonResult
        if key == .name {
            result =
                lhs.rawName == rhs.rawName
                ? .orderedSame
                : lhs.rawName.lexicographicallyPrecedes(rhs.rawName) ? .orderedAscending : .orderedDescending
        } else {
            let measure: ByteMeasure = key == .allocated ? .allocated : key == .dataFork ? .dataFork : .logical
            let a = lhs.bytes(measure)
            let b = rhs.bytes(measure)
            result = a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
        }
        return order == .forward
            ? result
            : result == .orderedAscending
                ? .orderedDescending
                : result == .orderedDescending ? .orderedAscending : .orderedSame
    }
}
struct BrowserHeader: View {
    var model: AppModel
    var compact = false
    @Bindable private var browser: BrowserModel
    init(model: AppModel, compact: Bool = false) {
        self.model = model
        self.compact = compact
        browser = model.browser
    }
    @State private var showFilters = false
    @State private var showDetails = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    browser.goUp()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless).disabled(browser.navigation.count <= browser.topLevel)
                .help("Enclosing Folder (⌘↑)").accessibilityLabel("Enclosing folder")
                breadcrumb
                Spacer(minLength: 8)
                Picker("Show", selection: $browser.largest) {
                    Text("Contents").tag(false)
                    Text("Largest Files").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Show this folder’s contents, or the largest files anywhere inside it")
                Toggle(isOn: $browser.showTreemap) {
                    Image(systemName: "square.grid.2x2")
                }
                .toggleStyle(.button).help("Show Folder Map").accessibilityLabel("Folder map")
                Button {
                    showFilters.toggle()
                } label: {
                    Image(
                        systemName: browser.filterLabels.isEmpty
                            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .help("Filters").accessibilityLabel(
                    browser.filterLabels.isEmpty ? "Filters" : "Filters, \(browser.filterLabels.count) active")
                .popover(isPresented: $showFilters) {
                    BrowserFilters(browser: browser, showsBackups: model.preferences.showsBackupAuditing)
                        .padding(20).frame(width: 320)
                }
                if compact {
                    Button {
                        showDetails.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .help("Show Details").accessibilityLabel("Details")
                    .popover(isPresented: $showDetails) { InspectorView(model: model).frame(width: 330, height: 560) }
                    .onChange(of: model.working) { if model.working { showDetails = false } }
                }
            }.controlSize(.regular)
            if !browser.filterLabels.isEmpty {
                HStack(spacing: 6) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(browser.filterLabels, id: \.self) {
                                Text($0).padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    }.scrollIndicators(.hidden)
                    Button("Clear") { browser.clearFilters() }.buttonStyle(.link)
                }.font(.caption)
            }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var rootIcon: String {
        guard let root = model.session?.roots.first else { return "folder" }
        if root.display == NSHomeDirectory() { return "house" }
        let values = try? root.url.resourceValues(forKeys: [.isVolumeKey])
        return values?.isVolume == true || root.display == "/System/Volumes/Data" ? "internaldrive" : "folder"
    }
    /// The folder path as navigation: the scanned location, then each opened folder; the last is the title.
    private var breadcrumb: some View {
        let single = browser.topLevel == 1 && !browser.navigation.isEmpty
        let folders = Array(browser.navigation.enumerated()).dropFirst(single ? 1 : 0)
        return HStack(spacing: 4) {
            crumb(browser.rootName, icon: rootIcon, current: browser.navigation.count <= browser.topLevel) {
                browser.back(to: browser.topLevel)
            }
            ForEach(folders, id: \.element.id) { index, entry in
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                crumb(entry.name, icon: nil, current: index == browser.navigation.count - 1) {
                    browser.back(to: index + 1)
                }
            }
        }
        .help(browser.currentPath)
        .contextMenu {
            Button("Copy Path") { copy(browser.currentPath) }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(
                    browser.currentDirectory.map { [$0.path.url] } ?? model.session?.roots.map(\.url) ?? [])
            }
        }
    }
    private func crumb(_ title: String, icon: String?, current: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let icon {
                Label { Text(title).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: icon) }
            } else {
                Text(title).lineLimit(1).truncationMode(.middle)
            }
        }
        .buttonStyle(.plain).lineLimit(1).truncationMode(.middle)
        .layoutPriority(current ? 1 : 0)
        .font(current ? .title3.weight(.semibold) : .title3)
        .foregroundStyle(current ? .primary : .secondary)
        .accessibilityAddTraits(current ? .isHeader : [])
    }
}
struct BrowserFilters: View {
    @Bindable var browser: BrowserModel
    var showsBackups = true
    var body: some View {
        Form {
            Picker("Size", selection: $browser.measure) {
                Text("On disk").tag(ByteMeasure.allocated)
                Text("Logical").tag(ByteMeasure.logical)
                Text("Data fork").tag(ByteMeasure.dataFork)
            }
            .help(
                "On disk is the space allocated. Shared storage and snapshots can mean deleting frees less than this.")
            Toggle("Show hidden items", isOn: $browser.showHidden)
            TextField("Minimum size", text: $browser.minimum, prompt: Text("e.g. 10m"))
            if browser.minimumInvalid {
                Text("Enter a size such as 10m.").font(.caption).foregroundStyle(.red)
            }
            TextField("Extension", text: $browser.fileExtension, prompt: Text("e.g. zip"))
            Picker("Recognized as", selection: $browser.family) {
                Text("Anything").tag("")
                ForEach(
                    [
                        ("javascript", "JavaScript"), ("rust", "Rust"), ("python", "Python"), ("swift", "Swift"),
                        ("xcode", "Xcode"), ("go", "Go"), ("gradle", "Gradle"), ("maven", "Maven"),
                        ("dotnet", ".NET"), ("chrome", "Chrome"), ("chromium", "Chromium"), ("intellij", "IntelliJ"),
                    ], id: \.0
                ) { Text($0.1).tag($0.0) }
            }
            Picker("Filesystem", selection: $browser.filesystem) {
                Text("Any").tag("")
                Text("APFS").tag("apfs")
                Text("HFS+").tag("hfs")
            }
            if showsBackups {
                Picker("Backup", selection: $browser.policyFilter) {
                    Text("Any").tag("")
                    Text("Included").tag("eligible")
                    Text("Excluded").tag("excluded")
                    Text("Not in a backed-up folder").tag("outsideScope")
                    Text("Unknown").tag("unknown")
                }
            }
            HStack {
                Spacer()
                Button("Clear Filters") { browser.clearFilters() }.disabled(browser.filterLabels.isEmpty)
            }
        }.formStyle(.columns)
    }
}
