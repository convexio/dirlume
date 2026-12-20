// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import DirlumeCore
import Foundation

/// Disk records reference one immutable plan; public records share its value in memory.
struct JournalRecord: Codable {
    var schemaVersion = 2
    var id: UUID
    var planID: UUID
    var planDigest: String
    var operationID: UUID
    var phase: ExecutionPhase
    var updated: Date
    var message: String
    var trashLocation: FilePath?
    var capturedToken: ChangeToken?
    var policyAfter: PolicyEvidence?

    init(_ record: ExecutionRecord, digest: String) {
        id = record.id
        planID = record.plan.id
        planDigest = digest
        operationID = record.operationID
        phase = record.phase
        updated = record.updated
        message = record.message
        trashLocation = record.trashLocation
        capturedToken = record.capturedToken
        policyAfter = record.policyAfter
    }
    func expanded(plan: ActionPlan) -> ExecutionRecord {
        var record = ExecutionRecord(
            id: id, plan: plan, operationID: operationID, phase: phase, message: message,
            trashLocation: trashLocation, capturedToken: capturedToken, policyAfter: policyAfter)
        record.updated = updated
        return record
    }
}

enum JournalIO {
    static func flush(_ path: FilePath) throws {
        let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC) }
        guard fd >= 0 else { throw Metadata.posix("Open journal") }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw Metadata.posix("Flush journal") }
        _ = fcntl(fd, F_FULLFSYNC)
        let parent = try Metadata.openDirectory(path.parent)
        defer { close(parent) }
        guard fsync(parent) == 0 else { throw Metadata.posix("Flush journal directory") }
    }
    static func write(_ bytes: Data, to path: FilePath) throws {
        try bytes.write(to: path.url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.display)
        try flush(path)
    }
    static func createPlan(_ bytes: Data, at path: FilePath) throws {
        // Publish a complete plan exclusively before any operation can reference it.
        let temporary = path.parent.appending(".plan-" + UUID().uuidString)
        defer { _ = temporary.withCString { unlink($0) } }
        let fd = temporary.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600) }
        guard fd >= 0 else { throw Metadata.posix("Create immutable plan") }
        defer { close(fd) }
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Metadata.posix("Write immutable plan") }
                offset += count
            }
        }
        guard fsync(fd) == 0 else { throw Metadata.posix("Flush immutable plan") }
        _ = fcntl(fd, F_FULLFSYNC)
        guard temporary.withCString({ source in path.withCString { renamex_np(source, $0, UInt32(RENAME_EXCL)) } }) == 0
        else { throw Metadata.posix("Publish immutable plan") }
        try flush(path)
    }
}
