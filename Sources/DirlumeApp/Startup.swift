// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import DirlumeCore
import SwiftUI

/// A location the startup screen offers: the remembered location, Home or a mounted local volume.
struct ScanLocation: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var roots: [FilePath]
    var iconPath: String
    var isVolume = false
    var total: Int64?
    var available: Int64?

    /// Mounted, browsable local volumes. The startup disk maps to its Data volume, where user files live.
    nonisolated static func volumes() -> [ScanLocation] {
        let keys: [URLResourceKey] = [
            .volumeNameKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey, .volumeIsBrowsableKey,
            .volumeIsRootFileSystemKey,
        ]
        let urls =
            FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes])
            ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsLocal == true,
                values.volumeIsBrowsable == true
            else { return nil }
            var root = url.path
            if values.volumeIsRootFileSystem == true,
                FileManager.default.fileExists(atPath: "/System/Volumes/Data/Users")
            {
                root = "/System/Volumes/Data"
            }
            let total = values.volumeTotalCapacity.map(Int64.init)
            let available = values.volumeAvailableCapacityForImportantUsage
            let name = values.volumeLocalizedName ?? values.volumeName ?? url.lastPathComponent
            return ScanLocation(
                id: "volume:" + url.path, title: name,
                subtitle: total.map { total in
                    ByteCountFormatter.string(fromByteCount: available ?? 0, countStyle: .file) + " available of "
                        + ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                } ?? url.path,
                roots: [FilePath(root)], iconPath: url.path, isVolume: true, total: total, available: available)
        }
    }
}

struct StartupLocationView: View {
    var model: AppModel
    @State private var volumes: [ScanLocation] = []
    @State private var selection: String?
    private var scanner: ScanController { model.scanner }
    private var locations: [ScanLocation] {
        let home = FilePath(NSHomeDirectory())
        var result: [ScanLocation] = []
        let remembered = model.preferences.startupRoots
        if !remembered.isEmpty && remembered != [home] {
            result.append(
                ScanLocation(
                    id: "last", title: remembered.map { $0.url.lastPathComponent }.joined(separator: ", "),
                    subtitle: "Last scanned · " + remembered.map { PathPresentation.abbreviated($0) }.joined(separator: ", "),
                    roots: remembered, iconPath: remembered[0].display))
        }
        result.append(
            ScanLocation(
                id: "home", title: "Home", subtitle: remembered == [home] ? "Last scanned · ~" : "Your files · ~",
                roots: [home], iconPath: home.display))
        return result + volumes
    }
    private var chosen: ScanLocation? { locations.first { $0.id == selection } ?? locations.first }
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    Image(systemName: "chart.pie.fill").font(.system(size: 44)).foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text("What’s Taking Up Space?").font(.largeTitle.bold())
                    Text("Choose a location to scan. Nothing is changed without your review.")
                        .foregroundStyle(.secondary)
                }
                if let notice = scanner.startupNotice {
                    Label(notice, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(spacing: 8) {
                    ForEach(locations) { location in
                        LocationCard(location: location, selected: chosen?.id == location.id)
                            .onTapGesture(count: 2) { scanner.scan(location.roots) }
                            .onTapGesture { selection = location.id }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(chosen?.id == location.id ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { selection = location.id }
                    }
                }
                if chosen?.isVolume == true {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "lock").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text("Some system and app folders can only be measured with Full Disk Access.")
                            .foregroundStyle(.secondary)
                        Button("Open Privacy Settings") {
                            if let url = URL(
                                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                            {
                                NSWorkspace.shared.open(url)
                            }
                        }.buttonStyle(.link)
                        Spacer(minLength: 0)
                    }.font(.callout)
                }
                HStack {
                    Button("Choose Folder…") { scanner.chooseRoots() }
                    if model.session != nil {
                        Button("Show Previous Results") { scanner.browseCachedResults() }
                            .help("Browse the last scan. Rescan before making changes.")
                    }
                    Spacer()
                    if scanner.startupHasRun && !scanner.startupReady { ProgressView().controlSize(.small) }
                    Button("Scan " + (chosen?.title ?? "")) {
                        if let chosen { scanner.scan(chosen.roots) }
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(chosen == nil)
                }
                .controlSize(.large)
                .disabled(!scanner.startupReady)
            }
            .frame(maxWidth: 560).padding(40).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .task { volumes = await Task.detached { ScanLocation.volumes() }.value }
    }
}

struct LocationCard: View {
    var location: ScanLocation
    var selected: Bool
    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: location.iconPath)).resizable()
                .frame(width: 36, height: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(location.title).font(.headline).lineLimit(1)
                if let total = location.total, total > 0, let available = location.available {
                    ProgressView(value: Double(max(0, total - available)), total: Double(total))
                        .progressViewStyle(.linear).tint(available * 10 < total ? .orange : .accentColor)
                        .accessibilityLabel("Used space")
                }
                Text(location.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5)).imageScale(.large)
                .accessibilityHidden(true)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10).fill(selected ? Color.accentColor.opacity(0.1) : Color.secondary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10).strokeBorder(
                selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 1.5 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct AppSettingsView: View {
    @Bindable var model: AppModel
    var body: some View {
        Form {
            Section {
                Toggle("Rescan the last location when Dirlume opens", isOn: $model.preferences.rescanOnLaunch)
                    .help("Only local folders are rescanned automatically.")
                Picker("Keep saved scans", selection: $model.preferences.scanRetention) {
                    Text("Latest only").tag(1)
                    ForEach([3, 10, 25, 100], id: \.self) { Text("Last \($0)").tag($0) }
                    Text("All").tag(0)
                }
                .help("Older scans are removed automatically. Scans you keep, and scans needed to undo a change, stay.")
            }
            Section {
                Toggle("Show Time Machine auditing", isOn: $model.preferences.showsBackupAuditing)
                Text("Check Time Machine exclusions and mark folders as important to protect them from cleanup.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Scan threads", selection: $model.preferences.scanWorkers) {
                    Text("Automatic").tag(0)
                    ForEach([1, 2, 4, 8, 12, 16, 32], id: \.self) { Text(String($0)).tag($0) }
                }
                .help("Applies to the next scan. Scans never cross into other volumes.")
            } header: {
                Text("Advanced")
            }
        }.formStyle(.grouped).frame(width: 460).fixedSize(horizontal: false, vertical: true)
            .onChange(of: model.preferences.rescanOnLaunch) { model.persist() }
            .onChange(of: model.preferences.scanWorkers) { model.persist() }
            .onChange(of: model.preferences.backupAuditing) { model.persist() }
            .onChange(of: model.preferences.scanRetention) {
                model.persist()
                model.storage.applyRetention()
            }
    }
}
