// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation
import CryptoKit
import CoreServices
import Darwin

// Experimental only. Every mutation is inside newly created probe fixtures,
// except native Trash moves of those same items followed by owned-item recovery.
let fm = FileManager.default
let args = CommandLine.arguments
func arg(_ name: String, default fallback: String? = nil) -> String {
    if let index = args.firstIndex(of: name), index + 1 < args.count { return args[index + 1] }
    if let fallback { return fallback }
    fatalError("Missing " + name)
}
let root = URL(fileURLWithPath: arg("--root"), isDirectory: true)
let output = URL(fileURLWithPath: arg("--output"))
let mode = arg("--mode", default: "suite")
var records: [[String: Any]] = []
var retainedTrash: [URL] = []

func errorShape(_ error: Error) -> [String: Any] {
    let error = error as NSError
    return ["domain": error.domain, "code": error.code]
}
func writeJSON(_ value: Any, _ url: URL) throws {
    try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
}
@MainActor func create(_ relative: String, _ data: Data = Data("reviewed".utf8)) throws -> URL {
    let url = root.appendingPathComponent(relative)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .withoutOverwriting)
    return url
}
func exists(_ url: URL) -> Bool {
    var s = stat()
    return lstat(url.path, &s) == 0
}
func token(_ url: URL) -> [String: Any] {
    var s = stat()
    guard lstat(url.path, &s) == 0 else { return ["errno": errno] }
    return token(s)
}
func token(_ s: stat) -> [String: Any] {
    return ["device": UInt64(s.st_dev), "inode": s.st_ino, "mode": Int(s.st_mode),
            "size": s.st_size, "mtimeSeconds": s.st_mtimespec.tv_sec, "mtimeNanos": s.st_mtimespec.tv_nsec,
            "ctimeSeconds": s.st_ctimespec.tv_sec, "ctimeNanos": s.st_ctimespec.tv_nsec,
            "links": Int(s.st_nlink)]
}
func fdToken(_ fd: Int32) -> [String: Any] {
    var s = stat()
    guard fstat(fd, &s) == 0 else { return ["errno": errno] }
    return token(s)
}
func sameIdentity(_ a: [String: Any], _ b: [String: Any]) -> Bool {
    return (a["device"] as? UInt64) == (b["device"] as? UInt64)
        && (a["inode"] as? UInt64) == (b["inode"] as? UInt64)
        && a["inode"] != nil && b["inode"] != nil
}
func equal(_ a: [String: Any], _ b: [String: Any]) -> Bool { NSDictionary(dictionary: a).isEqual(to: b) }
func digest(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while let data = try handle.read(upToCount: 512 * 1024), !data.isEmpty { hash.update(data: data) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}
func content(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }
@MainActor func manifest(_ directory: URL) throws -> [[String: Any]] {
    let iterator = fm.enumerator(at: directory, includingPropertiesForKeys: nil)!
    var result: [[String: Any]] = []
    while let item = iterator.nextObject() as? URL {
        let relative = String(item.path.dropFirst(directory.path.count + 1))
        var row = token(item)
        row["path"] = relative
        result.append(row)
        var s = stat()
        if lstat(item.path, &s) == 0 && s.st_mode & S_IFMT == S_IFLNK { iterator.skipDescendants() }
    }
    return result.sorted { ($0["path"] as! String) < ($1["path"] as! String) }
}
func manifestEqual(_ a: [[String: Any]], _ b: [[String: Any]]) -> Bool { NSArray(array: a).isEqual(to: b) }
@MainActor func record(_ name: String, _ data: [String: Any]) {
    records.append(["name": name, "observed": data])
}
@MainActor func trashOwned(_ url: URL) throws -> URL {
    // Containment is an experiment guard only. Do not reuse as a production scope check.
    guard url.path.hasPrefix(root.path + "/"), url.lastPathComponent.hasPrefix("Dirlume-SP004-") else {
        throw NSError(domain: "ProbeOwnership", code: 1)
    }
    var result: NSURL?
    try fm.trashItem(at: url, resultingItemURL: &result)
    guard let result else { throw NSError(domain: "MissingTrashURL", code: 1) }
    let destination = result as URL
    retainedTrash.append(destination)
    return destination
}
@MainActor func restoreOwned(_ trashed: URL, to original: URL) throws {
    try fm.moveItem(at: trashed, to: original)
    retainedTrash.removeAll { $0 == trashed }
}
@MainActor func capture(_ body: @MainActor () throws -> [String: Any]) -> [String: Any] {
    do { return try body() } catch { return ["error": errorShape(error)] }
}
func elapsed(_ work: () throws -> Void) rethrows -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    try work()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
}
func pathComponentsContained(_ parent: String, _ child: String) -> Bool {
    let p = URL(fileURLWithPath: parent).standardized.pathComponents
    let c = URL(fileURLWithPath: child).standardized.pathComponents
    return c.count >= p.count && Array(c.prefix(p.count)) == p
}
@MainActor func prepare() throws {
    guard !exists(root), root.lastPathComponent.hasPrefix("Dirlume-SP004-") else {
        throw NSError(domain: "ProbeOwnership", code: 2)
    }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("Dirlume-SP004-owned-fixture".utf8).write(to: root.appendingPathComponent(".owner"), options: .withoutOverwriting)
}
@MainActor func cleanSuite() {
    // Only move known returned Trash URLs back into this owned root. Never scan/empty Trash.
    var unresolved: [URL] = []
    for (index, item) in retainedTrash.enumerated() where exists(item) {
        let recovery = root.appendingPathComponent("recovered-\(index)")
        do { try fm.moveItem(at: item, to: recovery) } catch { unresolved.append(item) }
    }
    retainedTrash = unresolved
}

if mode == "suite" {
    try prepare()
    defer { cleanSuite() }

    record("target-replacement-rejected", capture {
        let target = try create("replace/target")
        let before = token(target)
        try fm.moveItem(at: target, to: target.deletingLastPathComponent().appendingPathComponent("original"))
        try Data("replacement".utf8).write(to: target)
        let after = token(target)
        return ["identityChanged": !sameIdentity(before, after), "freshTokenChanged": !equal(before, after),
                "replacementPreserved": try content(target) == "replacement"]
    })
    record("final-symlink-rejected", capture {
        let target = try create("leaf/target")
        let outside = try create("other/replacement")
        let before = token(target)
        try fm.removeItem(at: target)
        try fm.createSymbolicLink(at: target, withDestinationURL: outside)
        let fd = open(target.path, O_RDONLY | O_NOFOLLOW)
        let failure = errno
        if fd >= 0 { close(fd) }
        let after = token(target)
        return ["identityChanged": !sameIdentity(before, after), "openNoFollowResult": fd,
                "openNoFollowErrno": failure, "outsidePreserved": try content(outside) == "reviewed"]
    })
    record("ancestor-symlink-detected-with-descriptor-walk", capture {
        let target = try create("ancestor/current/target")
        _ = try create("ancestor/alternate/target", Data("other".utf8))
        let parent = target.deletingLastPathComponent()
        let parentFD = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard parentFD >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(parentFD) }
        let original = token(target)
        try fm.moveItem(at: parent, to: parent.deletingLastPathComponent().appendingPathComponent("moved"))
        try fm.createSymbolicLink(atPath: parent.path, withDestinationPath: "alternate")
        // O_NOFOLLOW on the final file does not protect intermediate ancestors.
        let unsafeFD = open(target.path, O_RDONLY | O_NOFOLLOW)
        let unsafe = fdToken(unsafeFD)
        if unsafeFD >= 0 { close(unsafeFD) }
        let ancestorFD = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        let ancestorError = errno
        if ancestorFD >= 0 { close(ancestorFD) }
        let boundFD = openat(parentFD, "target", O_RDONLY | O_NOFOLLOW)
        let bound = fdToken(boundFD)
        if boundFD >= 0 { close(boundFD) }
        return ["finalOnlyFollowedReplacementAncestor": !sameIdentity(original, unsafe),
                "walkRejectedSymlink": ancestorFD < 0, "walkErrno": ancestorError,
                "boundParentStillNamesOriginal": sameIdentity(original, bound)]
    })
    record("directory-root-token-misses-descendant-content-change", capture {
        let child = try create("dir-manifest/child", Data("aaaa".utf8))
        let directory = child.deletingLastPathComponent()
        let rootBefore = token(directory)
        let before = try manifest(directory)
        try Data("bbbb".utf8).write(to: child)
        return ["directoryRootUnchanged": equal(rootBefore, token(directory)),
                "manifestChanged": !manifestEqual(before, try manifest(directory))]
    })
    record("directory-addition-invalidates-manifest", capture {
        _ = try create("dir-add/child")
        let directory = root.appendingPathComponent("dir-add")
        let before = try manifest(directory)
        _ = try create("dir-add/new-child")
        return ["manifestChanged": !manifestEqual(before, try manifest(directory))]
    })
    record("retained-copy-content-change-rejected", capture {
        let remove = try create("duplicates/remove", Data("same-content".utf8))
        let keep = try create("duplicates/keep", Data("same-content".utf8))
        let expected = try digest(keep)
        let before = token(keep)
        try Data("edit-content".utf8).write(to: keep)
        return ["initialPairWasEqual": expected == (try digest(remove)), "sameLength": before["size"] as? Int64 == token(keep)["size"] as? Int64,
                "retainedHashChanged": try digest(keep) != expected, "freshTokenChanged": !equal(before, token(keep)),
                "removableCopyPreserved": exists(remove)]
    })
    record("retained-copy-missing-rejected", capture {
        let keep = try create("missing-keep/keep")
        let before = token(keep)
        try fm.removeItem(at: keep)
        return ["beforeExisted": before["inode"] != nil, "freshLookupErrno": token(keep)["errno"] ?? NSNull(),
                "rejectMissing": token(keep)["inode"] == nil]
    })
    record("held-descriptor-mutation-survives-staging", capture {
        let target = try create("stage-write/target", Data("before".utf8))
        let fd = open(target.path, O_WRONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(fd) }
        let before = try digest(target)
        let staged = target.deletingLastPathComponent().appendingPathComponent("staged")
        try fm.moveItem(at: target, to: staged)
        let bytes = Array("after!".utf8)
        let written = bytes.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        return ["writtenBytes": written, "sameBoundObject": sameIdentity(fdToken(fd), token(staged)),
                "stagedHashChanged": try digest(staged) != before]
    })
    record("hardlink-mutation-survives-staging", capture {
        let target = try create("stage-hardlink/target", Data("before".utf8))
        let alias = target.deletingLastPathComponent().appendingPathComponent("alias")
        try fm.linkItem(at: target, to: alias)
        let before = try digest(target)
        let staged = target.deletingLastPathComponent().appendingPathComponent("staged")
        try fm.moveItem(at: target, to: staged)
        let handle = try FileHandle(forWritingTo: alias)
        try handle.write(contentsOf: Data("after!".utf8)); try handle.close()
        return ["sameIdentity": sameIdentity(token(alias), token(staged)), "stagedHashChanged": try digest(staged) != before]
    })
    record("unique-open-is-not-a-content-freeze", capture {
        let target = try create("unique/target", Data("before".utf8))
        let writer = open(target.path, O_WRONLY | O_NOFOLLOW)
        let unique = open(target.path, O_RDONLY | O_NOFOLLOW | O_UNIQUE)
        let uniqueError = unique < 0 ? errno : 0
        defer { if writer >= 0 { close(writer) }; if unique >= 0 { close(unique) } }
        let before = try digest(target)
        let bytes = Array("after!".utf8)
        let written = bytes.withUnsafeBytes { pwrite(writer, $0.baseAddress, $0.count, 0) }
        let alias = target.deletingLastPathComponent().appendingPathComponent("alias")
        let linkResult = link(target.path, alias.path)
        let linkError = linkResult < 0 ? errno : 0
        let multiple = open(target.path, O_RDONLY | O_NOFOLLOW | O_UNIQUE)
        let multipleError = multiple < 0 ? errno : 0
        if multiple >= 0 { close(multiple) }
        return ["initialUniqueOpen": unique >= 0, "uniqueOpenErrno": uniqueError,
                "existingWriterStillWrites": written == 6, "hashChanged": try digest(target) != before,
                "laterHardlinkCreationResult": linkResult, "laterHardlinkErrno": linkError,
                "multiplyLinkedUniqueOpenResult": multiple, "multiplyLinkedUniqueOpenErrno": multipleError]
    })
    record("resolve-beneath-rejects-scope-escape", capture {
        _ = try create("beneath/root/inside")
        _ = try create("beneath/outside")
        let directory = root.appendingPathComponent("beneath/root")
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        defer { close(fd) }
        let inside = openat(fd, "inside", O_RDONLY | O_NOFOLLOW_ANY | O_RESOLVE_BENEATH)
        let inError = inside < 0 ? errno : 0
        if inside >= 0 { close(inside) }
        let outside = openat(fd, "../outside", O_RDONLY | O_NOFOLLOW_ANY | O_RESOLVE_BENEATH)
        let outError = outside < 0 ? errno : 0
        if outside >= 0 { close(outside) }
        return ["insideOpenSucceeded": inside >= 0, "insideErrno": inError,
                "escapeOpenRejected": outside < 0, "escapeErrno": outError]
    })
    record("stage-capture-postcheck-rejects-replacement", capture {
        let target = try create("capture/target")
        let parent = target.deletingLastPathComponent()
        let stagedDirectory = parent.appendingPathComponent("quarantine")
        try fm.createDirectory(at: stagedDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let pfd = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        let qfd = open(stagedDirectory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        defer { close(pfd); close(qfd) }
        let before = token(target)
        try fm.moveItem(at: target, to: parent.appendingPathComponent("original"))
        try Data("replacement".utf8).write(to: target)
        let result = renameatx_np(pfd, "target", qfd, "operation", UInt32(RENAME_EXCL))
        let renameError = result < 0 ? errno : 0
        let staged = stagedDirectory.appendingPathComponent("operation")
        let mismatch = !sameIdentity(before, token(staged))
        let rollback = renameatx_np(qfd, "operation", pfd, "target", UInt32(RENAME_EXCL))
        return ["captureResult": result, "captureErrno": renameError, "postcheckRejected": mismatch,
                "rollbackResult": rollback, "replacementPreserved": try content(target) == "replacement"]
    })
    record("valid-stage-postcheck-trash-restore", capture {
        let target = try create("valid-stage/Dirlume-SP004-" + UUID().uuidString)
        let parent = target.deletingLastPathComponent()
        let directory = parent.appendingPathComponent("quarantine")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let pfd = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        let qfd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        defer { close(pfd); close(qfd) }
        let expected = token(target)
        let expectedDigest = try digest(target)
        let operation = "Dirlume-SP004-" + UUID().uuidString
        let moved = renameatx_np(pfd, target.lastPathComponent, qfd, operation, UInt32(RENAME_EXCL))
        let staged = directory.appendingPathComponent(operation)
        let captured = token(staged)
        let match = try sameIdentity(expected, captured) && digest(staged) == expectedDigest
        guard match else { throw NSError(domain: "CaptureMismatch", code: 1) }
        let trashed = try trashOwned(staged)
        let trashMatch = try sameIdentity(expected, token(trashed)) && digest(trashed) == expectedDigest
        try restoreOwned(trashed, to: target)
        let ctimeChanged = expected["ctimeSeconds"] as? Int != captured["ctimeSeconds"] as? Int
            || expected["ctimeNanos"] as? Int != captured["ctimeNanos"] as? Int
        return ["captureResult": moved, "capturedIdentityAndDigestMatch": match,
                "renameChangedCTime": ctimeChanged, "trashIdentityAndDigestMatch": trashMatch,
                "restoredToOriginal": try digest(target) == expectedDigest]
    })
    record("stage-rollback-collision-preserves-both", capture {
        let target = try create("rollback/target")
        let parent = target.deletingLastPathComponent()
        let staged = parent.appendingPathComponent("operation")
        let pfd = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        defer { close(pfd) }
        let moved = renameatx_np(pfd, "target", pfd, "operation", UInt32(RENAME_EXCL))
        try Data("collision".utf8).write(to: target)
        let rollback = renameatx_np(pfd, "operation", pfd, "target", UInt32(RENAME_EXCL))
        let failure = errno
        return ["captureResult": moved, "rollbackResult": rollback, "rollbackErrno": failure,
                "collisionPreserved": try content(target) == "collision", "stagedOriginalPreserved": try content(staged) == "reviewed"]
    })
    record("nested-selection-components", [
        "childContained": pathComponentsContained("/scope/folder", "/scope/folder/child"),
        "similarPrefixNotContained": !pathComponentsContained("/scope/folder", "/scope/folder2"),
        "normalizedEscapeNotContained": !pathComponentsContained("/scope/folder", "/scope/folder/../other")
    ])
    record("policy-concurrent-ancestor-change", capture {
        let child = try create("policy/parent/child")
        let parent = child.deletingLastPathComponent()
        let before = CSBackupIsItemExcluded(child as CFURL, nil)
        let externalStatus = CSBackupSetItemExcluded(parent as CFURL, true, false)
        let inclusionStatus = CSBackupSetItemExcluded(child as CFURL, false, false)
        let after = CSBackupIsItemExcluded(child as CFURL, nil)
        let cleared = CSBackupSetItemExcluded(parent as CFURL, false, false)
        return ["before": before, "externalParentStatus": externalStatus, "childMutationStatus": inclusionStatus,
                "effectiveAfter": after, "parentCleanupStatus": cleared,
                "effectiveAfterCleanup": CSBackupIsItemExcluded(child as CFURL, nil)]
    })
    record("digest-cost", capture {
        let size = 16 * 1024 * 1024
        let url = try create("hash-cost/retained", Data(repeating: 0x5a, count: size))
        var times: [Double] = []
        for _ in 0..<3 { times.append(try elapsed { _ = try digest(url) }) }
        return ["bytes": size, "readBufferBytes": 512 * 1024, "milliseconds": times, "trials": times.count,
                "definition": "data-fork-only feasibility; SP-007 defines production content"]
    })
    record("manifest-cost", capture {
        for index in 0..<1000 { _ = try create("manifest-cost/file-\(index)", Data(repeating: 0x31, count: 128)) }
        let directory = root.appendingPathComponent("manifest-cost")
        var times: [Double] = []
        for _ in 0..<3 { times.append(try elapsed { _ = try manifest(directory) }) }
        return ["entries": 1000, "milliseconds": times, "trials": 3,
                "definition": "fresh path/native metadata manifest; not content quiescence proof"]
    })
    record("native-trash-and-collision-recovery", capture {
        let target = try create("trash/Dirlume-SP004-" + UUID().uuidString)
        let expected = token(target)
        let trashed = try trashOwned(target)
        let identityPreserved = sameIdentity(expected, token(trashed))
        let sourceAbsent = !exists(target)
        var againError: [String: Any] = [:]
        do { _ = try trashOwned(target) } catch { againError = errorShape(error) }
        try Data("collision".utf8).write(to: target)
        var collisionError: [String: Any] = [:]
        do { try restoreOwned(trashed, to: target) } catch { collisionError = errorShape(error) }
        let bothPreserved = try content(target) == "collision" && content(trashed) == "reviewed"
        let collision = target.deletingLastPathComponent().appendingPathComponent("collision")
        try fm.moveItem(at: target, to: collision)
        try restoreOwned(trashed, to: target)
        return ["sourceAbsentAfterTrash": sourceAbsent, "resultURLReturned": true, "identityPreserved": identityPreserved,
                "collisionError": collisionError, "bothPreserved": bothPreserved,
                "restoredContent": try content(target), "alreadyTrashedSourceRejected": !againError.isEmpty]
    })
    record("native-trash-race-demonstration", capture {
        let target = try create("trash-race/Dirlume-SP004-" + UUID().uuidString)
        let before = token(target)
        let held = open(target.path, O_RDONLY | O_NOFOLLOW)
        defer { close(held) }
        let old = target.deletingLastPathComponent().appendingPathComponent("reviewed-original")
        let interference = Process()
        interference.executableURL = URL(fileURLWithPath: args[0])
        interference.arguments = ["--mode", "interfere", "--root", root.path,
                                  "--target", "trash-race/" + target.lastPathComponent,
                                  "--output", root.appendingPathComponent("interference.json").path]
        try interference.run()
        interference.waitUntilExit()
        guard interference.terminationStatus == 0 else { throw NSError(domain: "InterferenceFailed", code: 1) }
        let replacementIdentity = token(target)
        let trashed = try trashOwned(target)
        let movedReplacement = sameIdentity(replacementIdentity, token(trashed))
        try restoreOwned(trashed, to: target)
        return ["heldDescriptorStillOriginal": sameIdentity(before, fdToken(held)),
                "separateInterferenceProcess": true,
                "trashMovedReplacementNotReviewedObject": movedReplacement && !sameIdentity(before, token(target)),
                "reviewedOriginalPreserved": try content(old) == "reviewed",
                "replacementRestored": try content(target) == "post-validation-replacement"]
    })
    record("cancellation-stops-new-operations", capture {
        var targets: [URL] = []
        for index in 0..<3 { targets.append(try create("cancel/Dirlume-SP004-\(index)-" + UUID().uuidString)) }
        var outcomes: [String] = []
        var firstTrash: URL?
        var cancelled = false
        for target in targets {
            if cancelled { outcomes.append("cancelled"); continue }
            firstTrash = try trashOwned(target)
            outcomes.append("succeeded")
            cancelled = true
        }
        let untouched = exists(targets[1]) && exists(targets[2])
        if let firstTrash { try restoreOwned(firstTrash, to: targets[0]) }
        return ["outcomes": outcomes, "unscheduledTargetsUnchanged": untouched,
                "allOwnedItemsRestored": targets.allSatisfy { exists($0) }]
    })
    record("directory-addition-after-validation-moves-unreviewed-child", capture {
        let name = "Dirlume-SP004-" + UUID().uuidString
        _ = try create("directory-race/" + name + "/reviewed-child")
        let directory = root.appendingPathComponent("directory-race/" + name)
        let before = try manifest(directory)
        _ = try create("directory-race/" + name + "/new-child")
        let changed = !manifestEqual(before, try manifest(directory))
        let trashed = try trashOwned(directory)
        let extraMoved = exists(trashed.appendingPathComponent("new-child"))
        try restoreOwned(trashed, to: directory)
        return ["manifestChangedAfterValidation": changed, "newChildMovedByNativeTrash": extraMoved,
                "bothChildrenRestored": exists(directory.appendingPathComponent("reviewed-child")) && exists(directory.appendingPathComponent("new-child"))]
    })
    cleanSuite()
    try writeJSON(["schemaVersion": 1, "mode": mode, "euidIsRoot": geteuid() == 0,
                   "os": ProcessInfo.processInfo.operatingSystemVersionString,
                   "records": records, "retainedTrashCount": retainedTrash.count], output)
} else if mode == "crash" {
    try prepare()
    let phase = arg("--phase")
    let target = try create("Dirlume-SP004-" + UUID().uuidString)
    let journal = root.appendingPathComponent("journal.json")
    var state: [String: Any] = ["phase": "started", "sourceName": target.lastPathComponent,
                                "sourceToken": token(target), "digest": try digest(target)]
    if phase == "after-mutation-with-bookmark" {
        let bookmark = try target.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        state["recoveryBookmark"] = bookmark.base64EncodedString()
    }
    if phase == "after-staging" {
        let directory = root.appendingPathComponent("quarantine")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        state["stagingRelative"] = "quarantine/operation"
        try writeJSON(state, journal)
        let pfd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        let qfd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard renameatx_np(pfd, target.lastPathComponent, qfd, "operation", UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        close(pfd); close(qfd)
        kill(getpid(), SIGKILL); _exit(99)
    }
    try writeJSON(state, journal)
    if phase == "before-mutation" { kill(getpid(), SIGKILL); _exit(99) }
    let trashed = try trashOwned(target)
    // Test oracle exists solely to recover our own fixture; reconciliation cannot consult it.
    try writeJSON(["trashURL": trashed.path, "sourceName": target.lastPathComponent], root.appendingPathComponent("cleanup-oracle.json"))
    if ["after-mutation-before-result", "after-mutation-with-bookmark"].contains(phase) {
        kill(getpid(), SIGKILL); _exit(99)
    }
    state["phase"] = "completed"
    state["trashURL"] = trashed.path
    try writeJSON(state, journal)
    kill(getpid(), SIGKILL)
    _exit(99)
} else if mode == "reconcile" || mode == "cleanup-only" {
    let state = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("journal.json"))) as! [String: Any]
    let target = root.appendingPathComponent(state["sourceName"] as! String)
    let before = state["sourceToken"] as! [String: Any]
    var outcome = "outcomeUnknown"
    var journalStaging: URL?
    var bookmarkResolvedMovedItem = false
    var bookmarkWasStale = false
    var bookmarkError: [String: Any] = [:]
    if let relative = state["stagingRelative"] as? String {
        let staged = root.appendingPathComponent(relative)
        if exists(staged), sameIdentity(before, token(staged)), try digest(staged) == state["digest"] as? String {
            outcome = "stagedObservedNeedsReview"
            journalStaging = staged
        }
    } else if let location = state["trashURL"] as? String, exists(URL(fileURLWithPath: location)) {
        let atTrash = URL(fileURLWithPath: location)
        if sameIdentity(before, token(atTrash)) { outcome = "succeededObserved" }
    } else if exists(target), sameIdentity(before, token(target)), try digest(target) == state["digest"] as? String {
        outcome = "notAppliedObserved"
    } else if mode != "cleanup-only", let encoded = state["recoveryBookmark"] as? String, let data = Data(base64Encoded: encoded) {
        do {
            let located = try URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &bookmarkWasStale)
            if exists(located), sameIdentity(before, token(located)), try digest(located) == state["digest"] as? String {
                bookmarkResolvedMovedItem = true
                outcome = "succeededObservedFromBookmark"
            }
        } catch { bookmarkError = errorShape(error) }
    }
    let oracleURL = root.appendingPathComponent("cleanup-oracle.json")
    var cleaned = true
    if let journalStaging, !exists(target) { try fm.moveItem(at: journalStaging, to: target) }
    if exists(oracleURL) {
        let oracle = try JSONSerialization.jsonObject(with: Data(contentsOf: oracleURL)) as! [String: Any]
        let trashURL = URL(fileURLWithPath: oracle["trashURL"] as! String)
        if exists(trashURL) {
            // Cleanup only after outcome is fixed, and only when our digest/identity match.
            if !exists(target), sameIdentity(before, token(trashURL)), try digest(trashURL) == state["digest"] as? String {
                try fm.moveItem(at: trashURL, to: target)
            } else { cleaned = false }
        }
    }
    try writeJSON(["phase": state["phase"] as! String, "outcome": outcome, "blindReplayAttempted": false,
                   "cleanupUsedSeparateOracleAfterInterpretation": exists(oracleURL), "ownedTrashRecovered": cleaned,
                   "sourceExistsAfterCleanup": exists(target), "bookmarkResolvedMovedItem": bookmarkResolvedMovedItem,
                   "bookmarkWasStale": bookmarkWasStale, "bookmarkError": bookmarkError], output)
} else if mode == "interfere" {
    let relative = arg("--target")
    guard root.lastPathComponent.hasPrefix("Dirlume-SP004-"),
          try content(root.appendingPathComponent(".owner")) == "Dirlume-SP004-owned-fixture",
          !relative.hasPrefix("/"), !relative.split(separator: "/").contains("..") else {
        throw NSError(domain: "ProbeOwnership", code: 3)
    }
    let target = root.appendingPathComponent(relative)
    guard target.lastPathComponent.hasPrefix("Dirlume-SP004-") else { throw NSError(domain: "ProbeOwnership", code: 4) }
    try fm.moveItem(at: target, to: target.deletingLastPathComponent().appendingPathComponent("reviewed-original"))
    try Data("post-validation-replacement".utf8).write(to: target, options: .withoutOverwriting)
    try writeJSON(["replacementCreated": true], output)
} else if mode == "volume-seed" {
    try prepare()
    let target = try create("Dirlume-SP004-volume-target")
    let values = try URL(fileURLWithPath: target.path).resourceValues(forKeys: [.volumeUUIDStringKey])
    let uuidDigest = SHA256.hash(data: Data((values.volumeUUIDString ?? "unavailable").utf8)).map { String(format: "%02x", $0) }.joined()
    try writeJSON(["token": token(target), "volumeUUIDHash": uuidDigest], output)
} else if mode == "volume-inspect" {
    let target = root.appendingPathComponent("Dirlume-SP004-volume-target")
    let baseline = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: arg("--baseline")))) as! [String: Any]
    let current = token(target)
    let values = try URL(fileURLWithPath: target.path).resourceValues(forKeys: [.volumeUUIDStringKey])
    let uuidDigest = SHA256.hash(data: Data((values.volumeUUIDString ?? "unavailable").utf8)).map { String(format: "%02x", $0) }.joined()
    let identityChanged = !sameIdentity(baseline["token"] as! [String: Any], current)
    let volumeChanged = uuidDigest != baseline["volumeUUIDHash"] as? String
    try writeJSON(["existsAtReusedPath": exists(target), "identityChanged": identityChanged,
                   "volumeUUIDChanged": volumeChanged,
                   "impostorPreserved": try content(target) == "impostor", "actionRejected": identityChanged || volumeChanged], output)
} else { fatalError("Unknown mode") }
