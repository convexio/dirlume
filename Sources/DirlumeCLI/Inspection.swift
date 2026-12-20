// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import Darwin
import DirlumeCore
import Foundation
import Recommendations

/// CLI evidence only. Location conventions and self-declared tags do not establish tool ownership.
struct Inspection: Encodable {
    var path: String
    var kind: EntryKind
    var status: String
    var classifications: [ClassificationEvidence]
    var locationRole: String?
    var locationEvidence: [String] = []
    var cacheTag = "missing-or-unverified"
    var indexedAllocatedTotal: Int64?
    var indexedFileCount: Int64?
    var unknownDescendants: Int64?
    var totalsFinalized: Bool?
    var measurement: String
    var reviewRequired = true
    var suggestedPreviewCommand: String?
    var cleanupScope: String?
    var cleanupCandidate: Bool
    var diagnostics: [ClassificationDiagnostic]
    var toolManaged: Bool
    var maintenanceCommands: [String]
    init(
        entry: FileEntry, classifications: [ClassificationEvidence], totalsFinalized: Bool? = nil,
        diagnostics: [ClassificationDiagnostic] = []
    ) {
        path = entry.path.display
        kind = entry.kind
        self.classifications = classifications
        self.diagnostics = diagnostics
        toolManaged = classifications.contains(where: \.isToolManagedCache)
        maintenanceCommands = classifications.compactMap { $0.maintenanceCommand(for: entry.path) }
        cleanupCandidate = classifications.contains(where: \.isCleanupCandidate)
        if classifications.contains(where: { $0.id == "homebrew.downloads" }) {
            cleanupScope = HomebrewCleanup.scope
            if let executable = HomebrewCleanup.defaultExecutable {
                suggestedPreviewCommand = HomebrewCleanup.command(
                    executable: executable, cache: entry.path.parent, dryRun: true)
            }
        }
        self.totalsFinalized = totalsFinalized
        indexedAllocatedTotal = totalsFinalized == true ? entry.allocatedTotal : nil
        indexedFileCount = totalsFinalized == true ? entry.fileCount : nil
        unknownDescendants = totalsFinalized == nil ? nil : entry.unknownCount
        measurement =
            totalsFinalized == true
            ? "Indexed unique totals; allocation is not reclaimable space"
            : totalsFinalized == false ? "Directory totals pending" : "No recursive size measurement"
        if entry.kind == .directory, !entry.cloud, entry.error == nil {
            if CacheLocations.current.userCacheRoots.contains(where: { $0.contains(entry.path) }) {
                locationRole = "user-cache-location"
                locationEvidence.append(
                    "Under a conventional user cache location; ownership and contents remain unverified")
            }
            var temporary = [FilePath("/private/tmp"), FilePath("/private/var/tmp")]
            let length = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
            if length > 0, length < 4096 {
                var bytes = [CChar](repeating: 0, count: length)
                if confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, length) == length {
                    if let resolved = bytes.withUnsafeBufferPointer({ realpath($0.baseAddress!, nil) }) {
                        temporary.append(FilePath(bytes: Data(bytes: resolved, count: strlen(resolved))))
                        free(resolved)
                    }
                }
            }
            if temporary.contains(where: { $0.contains(entry.path) }) {
                locationRole = "temporary-location"
                locationEvidence.append(
                    "Under a macOS temporary location; active files, sockets and retained work may be present")
            }
            if let tag = try? BoundedRead.data(entry.path.appending(CacheDirectoryTag.name)),
                tag.starts(with: CacheDirectoryTag.signature)
            {
                cacheTag = "valid-declaration"
                locationEvidence.append("Valid CACHEDIR.TAG declaration; no verified owner or regeneration guarantee")
            }
        }
        status =
            !classifications.isEmpty
            ? "recognized"
            : cacheTag == "valid-declaration"
                ? "declared-cache" : locationRole == nil ? "unrecognized" : "location-only"
    }
}
