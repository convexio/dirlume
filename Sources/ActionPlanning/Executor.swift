// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import BackupAudit
import Darwin
import DirlumeCore
import DuplicateAnalysis
import Foundation

public enum ExecutionPhase: String, Codable, Sendable {
    case prepared, capturing, captured, trashing, completed, held, refused, cancelled, outcomeUnknown, restored
}
public struct ExecutionRecord: Codable, Sendable, Identifiable {
    public var id: UUID
    public var plan: ActionPlan
    public var operationID: UUID
    public var phase: ExecutionPhase
    public var updated = Date()
    public var message: String
    public var trashLocation: FilePath?
    public var capturedToken: ChangeToken?
    public var policyAfter: PolicyEvidence?
    public init(
        id: UUID, plan: ActionPlan, operationID: UUID, phase: ExecutionPhase, message: String,
        trashLocation: FilePath? = nil, capturedToken: ChangeToken? = nil, policyAfter: PolicyEvidence? = nil
    ) {
        self.id = id
        self.plan = plan
        self.operationID = operationID
        self.phase = phase
        self.message = message
        self.trashLocation = trashLocation
        self.capturedToken = capturedToken
        self.policyAfter = policyAfter
    }
}
/// A journal file that could not be decoded or bound to its immutable plan. It is never reconciled,
/// restored or deleted automatically; it stays on disk for manual review.
public struct UnreadableJournalRecord: Sendable, Identifiable {
    public var file: FilePath
    /// Operation/record identifier from the file name; it also names the operation's private stage.
    public var recordID: UUID?
    public var planID: UUID?
    public var reason: String
    public var id: String { file.display }
}
public struct ActionJournal: Sendable {
    public var records: [ExecutionRecord]
    public var unreadable: [UnreadableJournalRecord]
}
public final class ActionExecutor: @unchecked Sendable {
    public let journalRoot: FilePath
    private let lock = NSRecursiveLock()
    public init(journalRoot: FilePath) throws {
        self.journalRoot = journalRoot
        try FileManager.default.createDirectory(
            at: journalRoot.url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    private var savedPlans: [UUID: String] = [:]
    private func save(_ record: ExecutionRecord) throws {
        let planDirectory = journalRoot.appending("Plans")
        try FileManager.default.createDirectory(
            at: planDirectory.url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let digest: String
        if let saved = savedPlans[record.plan.id] {
            digest = saved
        } else {
            digest = try record.plan.reviewDigest
            let planPath = planDirectory.appending(record.plan.id.uuidString + ".json")
            if (try? Metadata.token(planPath)) != nil {
                let existing = try Codec.decoder().decode(
                    ActionPlan.self,
                    from: BoundedRead.data(planPath, limit: ActionPlan.maximumEncodedBytes))
                guard try existing.reviewDigest == digest else {
                    throw DirlumeError.message("Persisted plan differs from the reviewed version")
                }
            } else {
                try JournalIO.createPlan(Codec.encoder().encode(record.plan), at: planPath)
            }
            savedPlans[record.plan.id] = digest
        }
        try JournalIO.write(
            Codec.encoder().encode(JournalRecord(record, digest: digest)),
            to: journalRoot.appending(record.id.uuidString + ".json"))
    }
    /// Complete history for callers that must account for every record (display, generation retention).
    /// Fails closed while any record is unreadable; `journal()` returns the readable part with the failures.
    public func records() throws -> [ExecutionRecord] {
        let journal = try journal()
        guard journal.unreadable.isEmpty else {
            throw DirlumeError.message(
                "Action history has \(journal.unreadable.count) unreadable record(s) kept for manual review: "
                    + journal.unreadable.map { $0.file.name + " (\($0.reason))" }.joined(separator: "; "))
        }
        return journal.records
    }
    /// Throws only when the journal directory itself cannot be listed. A corrupt record or missing
    /// plan is reported instead of blocking execution, reconciliation and restore of other records.
    public func journal() throws -> ActionJournal {
        try lock.withLock {
            var plans: [UUID: Result<(ActionPlan, String), Error>] = [:]
            var records: [ExecutionRecord] = []
            var unreadable: [UnreadableJournalRecord] = []
            for name in try Metadata.names(journalRoot, limit: .max) {
                let display = String(decoding: name, as: UTF8.self)
                guard display.hasSuffix(".json") else { continue }
                let path = journalRoot.appending(name)
                var planID: UUID?
                do {
                    let bytes = try BoundedRead.data(path, limit: 32 * 1024 * 1024)
                    if let stored = try? Codec.decoder().decode(JournalRecord.self, from: bytes) {
                        planID = stored.planID
                        guard stored.schemaVersion == 2 else {
                            throw DirlumeError.message("Unsupported journal version")
                        }
                        let loaded =
                            plans[stored.planID]
                            ?? Result {
                                let path = journalRoot.appending("Plans").appending(stored.planID.uuidString + ".json")
                                let plan = try Codec.decoder().decode(
                                    ActionPlan.self,
                                    from: BoundedRead.data(path, limit: 32 * 1024 * 1024))
                                guard plan.id == stored.planID else {
                                    throw DirlumeError.message("Journal plan identity differs")
                                }
                                return (plan, try plan.reviewDigest)
                            }
                        plans[stored.planID] = loaded
                        let (plan, digest) = try loaded.get()
                        guard digest == stored.planDigest,
                            plan.operations.contains(where: { $0.id == stored.operationID })
                        else { throw DirlumeError.message("Journal plan binding differs") }
                        records.append(stored.expanded(plan: plan))
                    } else {
                        // Schema-1 records embed the entire plan. Update them lazily on the next outcome write.
                        records.append(try Codec.decoder().decode(ExecutionRecord.self, from: bytes))
                    }
                } catch {
                    unreadable.append(
                        UnreadableJournalRecord(
                            file: path, recordID: UUID(uuidString: String(display.dropLast(5))), planID: planID,
                            reason: error.localizedDescription))
                }
            }
            return ActionJournal(
                records: records.sorted { $0.updated > $1.updated },
                unreadable: unreadable.sorted { $0.file < $1.file })
        }
    }
    /// Roots of readable records. `execute` separately refuses targets at or containing unreadable records' stages.
    public func recoveryRoots() throws -> [FilePath] { Self.recoveryRoots(try journal().records) }
    private static func recoveryRoots(_ records: [ExecutionRecord]) -> [FilePath] {
        var seen = Set<UUID>()
        return Array(
            Set(
                records.flatMap { record -> [FilePath] in
                    guard seen.insert(record.plan.id).inserted else { return [] }
                    return record.plan.operations.compactMap { $0.staging?.parent }
                }))
    }
    private func withJournalLease<T>(_ body: () throws -> T) throws -> T {
        let path = journalRoot.appending("actions.lock")
        let fd = path.withCString { open($0, O_CREAT | O_RDWR | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600) }
        guard fd >= 0 else { throw Metadata.posix("Open action lease") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw DirlumeError.message("Another process is updating action history")
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
    private func validateAncestors(_ op: PlannedOperation) throws {
        for binding in op.ancestors {
            let fd = try Metadata.openDirectory(binding.path)
            defer { close(fd) }
            var s = stat()
            guard fstat(fd, &s) == 0, binding.token.sameObject(ChangeToken(s)) else {
                throw DirlumeError.message("Ancestor binding changed since review")
            }
        }
    }
    private func validateManifest(_ op: PlannedOperation, at path: FilePath, captured: Bool, cancellation: Cancellation)
        throws
    {
        let current = try PlanBuilder.manifest(path, cancellation: cancellation)
        guard current.count == op.manifest.count else {
            throw DirlumeError.message("Descendant set changed since review")
        }
        for (expected, now) in zip(op.manifest, current) {
            let tokenMatches =
                captured && expected.relative.isEmpty
                ? expected.token.stableAcrossRename(now.token) : expected.token == now.token
            guard expected.relative == now.relative, tokenMatches, expected.digest == now.digest,
                expected.metadata == now.metadata
            else {
                throw DirlumeError.message(
                    "Captured identity, content, metadata or descendants differ from the reviewed plan")
            }
        }
    }
    private func validateRetained(_ op: PlannedOperation, cancellation: Cancellation) throws {
        for (binding, expected) in zip(op.retained, op.retainedDigests) {
            let now = try ContentHasher.hash(binding.path, cancellation: cancellation)
            guard now.token == binding.token, now.digest == expected.digest,
                now.metadataDigest == expected.metadataDigest
            else { throw DirlumeError.message("Retained copy changed; no replacement is chosen automatically") }
        }
    }
    /// Called only from the explicit plan-review action; receipt binds the exact serialized plan.
    public func execute(_ plan: ActionPlan, reviewDigest: String, cancellation: Cancellation = Cancellation()) throws
        -> [ExecutionRecord]
    {
        try lock.withLock {
            try withJournalLease {
                try plan.validateLimits()
                guard plan.schemaVersion == 1, plan.bootSession != "unavailable",
                    plan.bootSession == SystemIdentity.bootSession, try plan.reviewDigest == reviewDigest
                else { throw DirlumeError.message("Review receipt does not match this plan") }
                // A reviewed version is single-use, including failed/interrupted attempts.
                let current = try journal()
                let history = current.records
                let operationIDs = Set(plan.operations.map(\.id))
                guard !history.contains(where: { $0.plan.id == plan.id }),
                    !current.unreadable.contains(where: {
                        $0.planID == plan.id || $0.recordID.map(operationIDs.contains) == true
                    })
                else {
                    throw DirlumeError.message("Plan was already attempted; create and review a new version")
                }
                let registered = [journalRoot.parent] + Self.recoveryRoots(history)
                // An unreadable record's plan is unknown, but its stage name derives from the record ID.
                let unreadableStages = Set(
                    current.unreadable.compactMap { $0.recordID.map { Data((".dirlume-stage-" + $0.uuidString).utf8) } }
                )
                var results: [ExecutionRecord] = []
                for op in plan.operations {
                    var r = ExecutionRecord(
                        id: op.id, plan: plan, operationID: op.id, phase: .prepared,
                        message: "Intent persisted before mutation")
                    try save(r)
                    if cancellation.isCancelled {
                        r.phase = .cancelled
                        r.message = "Not scheduled after cancellation"
                        try save(r)
                        results.append(r)
                        continue
                    }
                    var stageCreated = false
                    do {
                        try validateAncestors(op)
                        // Validated manifests list every captured descendant, so a held stage inside
                        // the target is found without knowing the unreadable record's plan.
                        guard !registered.contains(where: { $0.contains(op.source) || op.source.contains($0) }),
                            !op.source.bytes.split(separator: 47).contains(where: {
                                unreadableStages.contains(Data($0))
                            }),
                            !op.manifest.contains(where: {
                                $0.relative.split(separator: 47).contains { unreadableStages.contains(Data($0)) }
                            })
                        else {
                            throw DirlumeError.message("Target overlaps registered engine/recovery state")
                        }
                        guard let volume = op.volumeUUID, try Metadata.observe(op.source).volumeUUID == volume else {
                            throw DirlumeError.message("Volume binding changed or is unavailable")
                        }
                        guard try Metadata.token(op.source) == op.token else {
                            throw DirlumeError.message("Target changed before capture")
                        }
                        if op.kind != .trash {
                            r.phase = .capturing
                            try save(r)
                            r.policyAfter = try TimeMachineAudit.applyItemExclusion(
                                op.kind == .timeMachineExclude, path: op.source, expected: op.token,
                                before: op.beforePolicy ?? .unknown)
                            r.phase = .completed
                            r.message = r.policyAfter!.reason
                            r.updated = Date()
                            try save(r)
                            results.append(r)
                            continue
                        }
                        guard let stage = op.staging, !op.source.contains(journalRoot), !op.source.contains(stage),
                            !journalRoot.contains(op.source)
                        else { throw DirlumeError.message("Capture overlaps protected engine state") }
                        try validateManifest(op, at: op.source, captured: false, cancellation: cancellation)
                        try validateRetained(op, cancellation: cancellation)
                        // mkdir is exclusive, on the source parent's volume. Never reuse an existing stage.
                        guard stage.parent.withCString({ mkdir($0, 0o700) }) == 0 else {
                            throw Metadata.posix("Create private stage")
                        }
                        stageCreated = true
                        let parent = try Metadata.openDirectory(op.source.parent)
                        let staged = try Metadata.openDirectory(stage.parent)
                        defer {
                            close(parent)
                            close(staged)
                        }
                        var ps = stat()
                        var ss = stat()
                        guard fstat(parent, &ps) == 0, fstat(staged, &ss) == 0, ps.st_dev == ss.st_dev,
                            op.ancestors.first!.token.sameObject(ChangeToken(ps)), ss.st_uid == getuid(),
                            ss.st_mode & 0o777 == 0o700
                        else { throw DirlumeError.message("Staging ownership/volume precondition failed") }
                        r.phase = .capturing
                        r.message = "Exclusive reversible capture requested"
                        try save(r)
                        let leaf = FilePath(bytes: Data(op.source.bytes.split(separator: 47).last!))
                        let renamed = leaf.withCString { name in
                            renameatx_np(parent, name, staged, "item", UInt32(RENAME_EXCL))
                        }
                        guard renamed == 0 else { throw Metadata.posix("Capture refused; no copy/remove fallback") }
                        _ = fsync(parent)
                        _ = fsync(staged)
                        r.phase = .captured
                        r.message = "Item temporarily moved to \(stage.display)"
                        r.capturedToken = try Metadata.token(stage)
                        try save(r)
                        try validateManifest(op, at: stage, captured: true, cancellation: cancellation)
                        try validateRetained(op, cancellation: cancellation)
                        guard try Metadata.token(stage) == r.capturedToken else {
                            throw DirlumeError.message("Captured item changed before Trash")
                        }
                        r.phase = .trashing
                        try save(r)
                        var actual: NSURL?
                        try FileManager.default.trashItem(at: stage.url, resultingItemURL: &actual)
                        guard let actual else {
                            throw DirlumeError.message("Native Trash did not return a recovery location")
                        }
                        r.trashLocation = FilePath(actual as URL)
                        r.phase = .completed
                        r.message =
                            "Moved to native Trash. Actual recovery location recorded; storage reclamation is not guaranteed."
                        r.updated = Date()
                        try save(r)
                        _ = stage.parent.withCString { rmdir($0) }
                    } catch {
                        let moved = op.staging.flatMap { try? Metadata.token($0) } != nil
                        if r.phase == .trashing {
                            r.phase = .outcomeUnknown
                        } else if moved {
                            r.phase = .held
                        } else if r.phase == .capturing && op.kind != .trash {
                            r.phase = .outcomeUnknown
                        } else {
                            r.phase = .refused
                            // Nothing was captured: remove this attempt's own empty stage (rmdir never removes contents).
                            if stageCreated, let stage = op.staging { _ = stage.parent.withCString { rmdir($0) } }
                        }
                        r.message =
                            error.localizedDescription
                            + (moved
                                ? ". Temporary movement occurred; captured item is held for exclusive recovery." : "")
                        r.updated = Date()
                        try save(r)
                    }
                    results.append(r)
                }
                return results
            }
        }
    }
    public func reconcile() throws -> [ExecutionRecord] {
        try lock.withLock {
            try withJournalLease {
                var output: [ExecutionRecord] = []
                for var r in try journal().records
                where [.prepared, .capturing, .captured, .trashing].contains(r.phase)
                    || (r.phase == .held && r.capturedToken == nil)
                {
                    let op = r.plan.operations.first { $0.id == r.operationID }!
                    if let stage = op.staging, let observed = try? Metadata.token(stage) {
                        r.phase = .held
                        // A rename may succeed before its result token reaches the journal.
                        // Bind only the reviewed object, through the private anchored stage.
                        if r.capturedToken == nil, observed.sameObject(op.token),
                            (try? validateRecoveryStage(op, token: observed)) != nil
                        {
                            r.capturedToken = observed
                        }
                        r.message =
                            r.capturedToken != nil
                            ? "Staged object identified after interruption; exclusive recovery is available. No mutation was replayed."
                            : "Staged object identity is unresolved. Reveal the held location for manual recovery; no mutation was replayed."
                    } else if let trash = r.trashLocation, let token = try? Metadata.token(trash),
                        token.sameObject(op.token)
                    {
                        r.phase = .completed
                        r.message = "Recorded Trash location observed after interruption"
                    } else if let token = try? Metadata.token(op.source), token == op.token, r.phase != .trashing {
                        r.phase = .refused
                        r.message = "Source observed; no mutation replayed"
                    } else {
                        r.phase = .outcomeUnknown
                        r.message =
                            "Outcome cannot be established from source/stage/recorded Trash. No mutation replayed."
                    }
                    r.updated = Date()
                    try save(r)
                    output.append(r)
                }
                return output
            }
        }
    }
    private func validateRecoveryStage(_ op: PlannedOperation, token: ChangeToken) throws {
        try validateAncestors(op)
        guard let stage = op.staging, token.device == op.token.device else {
            throw DirlumeError.message("Recovery volume differs")
        }
        let fd = try Metadata.openDirectory(stage.parent)
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_uid == getuid(), s.st_mode & 0o777 == 0o700,
            Int64(s.st_dev) == token.device, try Metadata.token(stage) == token
        else {
            throw DirlumeError.message("Recovery stage binding changed")
        }
    }
    public func restore(recordID: UUID) throws -> ExecutionRecord {
        try lock.withLock {
            try withJournalLease {
                guard var r = try journal().records.first(where: { $0.id == recordID }),
                    let op = r.plan.operations.first(where: { $0.id == r.operationID }), op.kind == .trash,
                    [.held, .completed].contains(r.phase), let from = r.trashLocation ?? op.staging
                else { throw DirlumeError.message("No established recovery location") }
                try validateAncestors(op)
                guard let expected = r.capturedToken, try Metadata.token(from).sameObject(expected) else {
                    throw DirlumeError.message("Recovery object identity changed")
                }
                // Exclusive rename preserves both objects if the original path is occupied.
                let sourceParent = try Metadata.openDirectory(from.parent)
                let targetParent = try Metadata.openDirectory(op.source.parent)
                defer {
                    close(sourceParent)
                    close(targetParent)
                }
                var parentStat = stat()
                guard fstat(targetParent, &parentStat) == 0,
                    op.ancestors.first?.token.sameObject(ChangeToken(parentStat)) == true
                else {
                    throw DirlumeError.message("Restore parent binding changed")
                }
                let sourceName = Data(from.bytes.split(separator: 47).last!)
                var sourceStat = stat()
                guard
                    FilePath(bytes: sourceName).withCString({
                        fstatat(sourceParent, $0, &sourceStat, AT_SYMLINK_NOFOLLOW)
                    }) == 0,
                    ChangeToken(sourceStat).sameObject(expected)
                else {
                    throw DirlumeError.message("Recovery leaf binding changed")
                }
                let targetName = Data(op.source.bytes.split(separator: 47).last!)
                let result = FilePath(bytes: sourceName).withCString { source in
                    FilePath(bytes: targetName).withCString { target in
                        renameatx_np(sourceParent, source, targetParent, target, UInt32(RENAME_EXCL))
                    }
                }
                if result == 0 {
                    _ = fsync(sourceParent)
                    _ = fsync(targetParent)
                }
                guard result == 0 else {
                    throw Metadata.posix("Restore refused; source collision or unavailable volume")
                }
                r.phase = .restored
                r.updated = Date()
                r.message = "Restored to original path with no-overwrite semantics"
                try save(r)
                return r
            }
        }
    }
}
