// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import BackupAudit
import CryptoKit
import Darwin
import DirlumeCore
import DuplicateAnalysis
import Foundation

public struct ManifestItem: Codable, Sendable {
    public var relative: Data
    public var token: ChangeToken
    public var digest: String?
    public var metadata: String?
}
public struct Binding: Codable, Sendable {
    public var path: FilePath
    public var token: ChangeToken
}
public enum OperationKind: String, Codable, Sendable { case trash, timeMachineExclude, timeMachineInclude }
public struct PlannedOperation: Codable, Sendable, Identifiable {
    public var id: UUID
    public var kind: OperationKind
    public var source: FilePath
    public var volumeUUID: String?
    public var staging: FilePath?
    public var token: ChangeToken
    public var ancestors: [Binding]
    public var manifest: [ManifestItem]
    public var retained: [Binding]
    public var retainedDigests: [ContentDigest]
    public var beforePolicy: PolicyState?
    public var logicalBytes: Int64
    public var allocatedBytes: Int64
}
public struct ActionPlan: Codable, Sendable, Identifiable {
    public var schemaVersion = 1
    public var id = UUID()
    public var version = 1
    public var created = Date()
    public var bootSession = SystemIdentity.bootSession
    public var generation: Int64
    public var operations: [PlannedOperation]
    public var assumptions = [
        "Quiescent local APFS/HFS+ scope; staging is reversible namespace capture, not a content snapshot",
        "Existing descriptors or hard-link aliases may mutate content; an initial unique-open guard is not a persistent lease",
        "Capture may temporarily move an unexpected replacement; mismatches are held for recovery",
        "Trash and snapshots may retain allocation; byte estimates are not guaranteed reclaimed space",
    ]
    public static let maximumOperations = 256
    public static let maximumManifestEntries = 20_000
    public static let maximumEncodedBytes = 16 * 1024 * 1024
    public func validateLimits() throws {
        guard !operations.isEmpty, operations.count <= Self.maximumOperations,
            Set(operations.map(\.id)).count == operations.count,
            operations.reduce(0, { $0 + $1.manifest.count }) <= Self.maximumManifestEntries,
            operations.allSatisfy({ $0.retained.count == $0.retainedDigests.count }),
            try Codec.encoder().encode(self).count <= Self.maximumEncodedBytes
        else {
            throw DirlumeError.message(
                "Plan exceeds 256 operations, 20,000 total manifest entries or 16 MiB; choose a smaller selection")
        }
    }
    public var reviewDigest: String {
        get throws { SHA256.hash(data: try Codec.encoder().encode(self)).map { String(format: "%02x", $0) }.joined() }
    }
}
public struct PlanBuilder: Sendable {
    public var protectedRoots: [FilePath]
    public init(protectedRoots: [FilePath]) { self.protectedRoots = protectedRoots }
    public func trash(
        entries: [FileEntry], retained: [FileEntry] = [], generation: Int64, cancellation: Cancellation = Cancellation()
    ) throws -> ActionPlan {
        let paths = normalizedRoots(entries.map(\.path))
        guard !paths.isEmpty else { throw DirlumeError.message("Select exact cleanup targets") }
        guard paths.count <= ActionPlan.maximumOperations else {
            throw DirlumeError.message("Choose at most 256 cleanup targets per plan")
        }
        guard (entries + retained).allSatisfy({ $0.generation == generation }) else {
            throw DirlumeError.message("Selected evidence belongs to another scan generation")
        }
        // Each retained copy is hashed once and bound into every operation that relies on it.
        let retainedDigests = try retained.map { e -> ContentDigest in
            try cancellation.check()
            let digest = try ContentHasher.hash(e.path, cancellation: cancellation)
            guard digest.token == e.token else {
                throw DirlumeError.message("Retained copy changed since analysis")
            }
            return digest
        }
        var operations: [PlannedOperation] = []
        var manifestCount = 0
        for path in paths {
            try cancellation.check()
            guard !protectedRoots.contains(where: { $0.contains(path) || path.contains($0) }),
                !retained.contains(where: { path.contains($0.path) })
            else {
                throw DirlumeError.message("Target contains protected engine state, important data or a retained copy")
            }
            guard let entry = entries.first(where: { $0.path == path }), let expected = entry.token,
                try Metadata.token(path) == expected
            else { throw DirlumeError.message("Target changed since scan; rescan before planning") }
            let id = UUID()
            let stage = path.parent.appending(".dirlume-stage-" + id.uuidString).appending("item")
            guard !path.contains(stage) else { throw DirlumeError.message("Staging would be inside the target") }
            let manifest = try Self.manifest(path, cancellation: cancellation)
            manifestCount += manifest.count
            guard manifestCount <= ActionPlan.maximumManifestEntries else {
                throw DirlumeError.message("Combined manifest exceeds 20,000 entries; choose a smaller selection")
            }
            if !retainedDigests.isEmpty {
                guard expected.kind == .file, let content = manifest.first?.digest,
                    retainedDigests.allSatisfy({ $0.digest == content && $0.metadataDigest == manifest.first?.metadata }
                    )
                else { throw DirlumeError.message("Retained content or metadata differs; manual review is required") }
            }
            operations.append(
                PlannedOperation(
                    id: id, kind: .trash, source: path, volumeUUID: entry.volumeUUID, staging: stage, token: expected,
                    ancestors: try Self.ancestors(path), manifest: manifest,
                    retained: zip(retained, retainedDigests).map { Binding(path: $0.0.path, token: $0.1.token) },
                    retainedDigests: retainedDigests, beforePolicy: nil, logicalBytes: entry.logicalTotal,
                    allocatedBytes: entry.allocatedTotal))
        }
        let plan = ActionPlan(generation: generation, operations: operations)
        try plan.validateLimits()
        return plan
    }
    public func timeMachine(entry: FileEntry, excluded: Bool, generation: Int64) throws -> ActionPlan {
        guard entry.generation == generation, let token = entry.token, try Metadata.token(entry.path) == token else {
            throw DirlumeError.message("Target changed")
        }
        let before = TimeMachineAudit.policy(entry.path)
        guard before.state != .unknown else { throw DirlumeError.message("Current policy is unresolved") }
        let op = PlannedOperation(
            id: UUID(), kind: excluded ? .timeMachineExclude : .timeMachineInclude, source: entry.path,
            volumeUUID: entry.volumeUUID, staging: nil, token: token, ancestors: try Self.ancestors(entry.path),
            manifest: [], retained: [], retainedDigests: [], beforePolicy: before.state,
            logicalBytes: entry.logicalTotal, allocatedBytes: entry.allocatedTotal)
        var plan = ActionPlan(generation: generation, operations: [op])
        plan.assumptions = [
            "Item change only. An inherited/system/path exclusion may remain active; effective policy is reread after mutation.",
            "No ancestor/volume exclusion is changed. Directory policy changes affect all descendants.",
        ]
        return plan
    }
    static func ancestors(_ path: FilePath) throws -> [Binding] {
        var p = path.parent
        var result: [Binding] = []
        for _ in 0..<256 {
            let token = try Metadata.token(p)
            guard token.kind == .directory else { throw DirlumeError.message("Ancestor is not an ordinary directory") }
            let fd = try Metadata.openDirectory(p)
            close(fd)
            if try Metadata.observe(p).package {
                throw DirlumeError.message("Package-internal cleanup requires separate manual handling")
            }
            result.append(Binding(path: p, token: token))
            if p == p.parent { return result }
            p = p.parent
        }
        throw DirlumeError.message("Ancestor depth budget exceeded")
    }
    static func manifest(_ root: FilePath, cancellation: Cancellation) throws -> [ManifestItem] {
        let start = try Metadata.observe(root)
        guard let token = start.token, !start.cloud, !start.package, ["apfs", "hfs"].contains(start.filesystem ?? "")
        else {
            throw DirlumeError.message(
                "Automatic capture supports local APFS/HFS+ regular files and directories, outside packages and cloud scopes"
            )
        }
        var pending: [FilePath] = [root]
        var result: [ManifestItem] = []
        while let path = pending.popLast() {
            try cancellation.check()
            guard result.count < 10000 else {
                throw DirlumeError.message("Manifest exceeds 10,000 entries; choose a narrower scope")
            }
            let e = try Metadata.observe(path)
            guard e.error == nil else { throw DirlumeError.message("Incomplete filesystem metadata prevents capture") }
            guard let t = e.token, t.device == token.device, !e.cloud, !e.package else {
                throw DirlumeError.message("Cloud, package or mounted descendant requires separate review")
            }
            var digest: String?
            var metadata: String?
            switch t.kind {
            case .file:
                guard t.links == 1 else { throw DirlumeError.message("Multiply linked files require manual review") }
                let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_UNIQUE) }
                guard fd >= 0 else {
                    throw DirlumeError.message(
                        "Unique-open precondition failed; item may have an active writer or alias")
                }
                defer { close(fd) }
                let d = try ContentHasher.hash(path, cancellation: cancellation)
                digest = d.digest
                metadata = d.metadataDigest
            case .directory:
                let before = t
                let names = try Metadata.names(path, cancellation: cancellation)
                guard names.count + result.count + pending.count < 10000 else {
                    throw DirlumeError.message("Manifest exceeds entry budget")
                }
                pending += names.map { path.appending($0) }
                guard try Metadata.token(path) == before else {
                    throw DirlumeError.message("Directory changed during manifest collection")
                }
                metadata = try ContentHasher.metadataDigest(path)
            default: throw DirlumeError.message("Links and special descendants require separate manual handling")
            }
            result.append(
                ManifestItem(
                    relative: Data(path.bytes.dropFirst(root.bytes.count)), token: t, digest: digest, metadata: metadata
                ))
        }
        return result.sorted { $0.relative.lexicographicallyPrecedes($1.relative) }
    }
}
