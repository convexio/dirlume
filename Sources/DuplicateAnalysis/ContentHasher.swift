// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation

public struct ContentDigest: Codable, Equatable, Sendable {
    public let definition: String
    public let digest: String
    public let metadataDigest: String
    public let token: ChangeToken
    public let resourceBytes: Int
    public let bytesRead: Int64
    public let completed: Date
}
public enum ContentHasher {
    public static func hash(_ path: FilePath, cancellation: Cancellation = Cancellation()) throws -> ContentDigest {
        let initial = try Metadata.token(path)
        guard initial.kind == .file, !initial.dataless else {
            throw DirlumeError.message("Hashing requires a local regular file; cloud placeholders are skipped")
        }
        let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK) }
        guard fd >= 0 else { throw Metadata.posix("Open content") }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, ChangeToken(before) == initial else {
            throw DirlumeError.message("File changed before hashing")
        }
        func resourceLength() throws -> Int {
            let n = fgetxattr(fd, "com.apple.ResourceFork", nil, 0, 0, 0)
            if n < 0 && errno == ENOATTR { return 0 }
            guard n >= 0, n <= Int(UInt32.max) else {
                throw DirlumeError.message("Resource fork length unavailable or exceeds supported offsets")
            }
            return n
        }
        let length = try resourceLength()
        let metadataBefore = try metadata(fd, before)
        var digest = SHA256()
        digest.update(data: Data("DIRLUME-CONTENT\0v1\0".utf8))
        func frame(_ tag: UInt8, _ n: UInt64) {
            digest.update(data: Data([tag]))
            var be = n.bigEndian
            withUnsafeBytes(of: &be) { digest.update(data: Data($0)) }
        }
        frame(1, UInt64(before.st_size))
        var buffer = [UInt8](repeating: 0, count: 65536)
        var readBytes: Int64 = 0
        while readBytes < before.st_size {
            try cancellation.check()
            let n = read(fd, &buffer, min(buffer.count, Int(before.st_size - readBytes)))
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw DirlumeError.message("Content read failed or ended early") }
            digest.update(data: Data(buffer.prefix(n)))
            readBytes += Int64(n)
        }
        var extra: UInt8 = 0
        guard read(fd, &extra, 1) == 0 else { throw DirlumeError.message("File grew while hashing") }
        frame(2, UInt64(length))
        var resourceRead = 0
        while resourceRead < length {
            try cancellation.check()
            let wanted = min(buffer.count, length - resourceRead)
            let n = fgetxattr(fd, "com.apple.ResourceFork", &buffer, wanted, UInt32(resourceRead), 0)
            guard n > 0, n <= wanted else { throw DirlumeError.message("Resource fork read failed") }
            digest.update(data: Data(buffer.prefix(n)))
            resourceRead += n
        }
        var after = stat()
        guard fstat(fd, &after) == 0 else { throw Metadata.posix("Recheck hashed content") }
        guard ChangeToken(after) == initial else {
            throw DirlumeError.message("File change token changed while hashing")
        }
        guard try Metadata.token(path) == initial else {
            throw DirlumeError.message("File path binding changed while hashing")
        }
        guard try resourceLength() == length else {
            throw DirlumeError.message("Resource fork length changed while hashing")
        }
        guard try metadata(fd, after) == metadataBefore else {
            throw DirlumeError.message("Extended metadata changed while hashing")
        }
        return ContentDigest(
            definition: "dirlume-forks-v1", digest: digest.finalize().map { String(format: "%02x", $0) }.joined(),
            metadataDigest: metadataBefore, token: initial, resourceBytes: length, bytesRead: readBytes + Int64(length),
            completed: Date())
    }
    public static func fingerprint(_ path: FilePath, cancellation: Cancellation = Cancellation()) throws -> String {
        let before = try Metadata.token(path)
        guard before.kind == .file, !before.dataless else {
            throw DirlumeError.message("Cloud or nonregular candidate skipped")
        }
        let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK) }
        guard fd >= 0 else { throw Metadata.posix("Fingerprint") }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, ChangeToken(s) == before else {
            throw DirlumeError.message("Fingerprint binding changed")
        }
        var hash = SHA256()
        var bytes = [UInt8](repeating: 0, count: 65536)
        for offset in Set([Int64(0), max(0, before.size - 65536)]).sorted() {
            try cancellation.check()
            let wanted = min(65536, Int(before.size - offset))
            let n = pread(fd, &bytes, wanted, offset)
            guard n == wanted else { throw DirlumeError.message("Incomplete fingerprint") }
            hash.update(data: Data(bytes.prefix(n)))
        }
        guard fstat(fd, &s) == 0, ChangeToken(s) == before, try Metadata.token(path) == before else {
            throw DirlumeError.message("Fingerprint changed")
        }
        return "\(before.size):" + hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    public static func metadataDigest(_ path: FilePath) throws -> String {
        let token = try Metadata.token(path)
        guard !token.dataless else { throw DirlumeError.message("Cloud metadata unsupported") }
        let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK) }
        guard fd >= 0 else { throw Metadata.posix("Read metadata") }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, ChangeToken(s) == token else {
            throw DirlumeError.message("Metadata binding changed")
        }
        let digest = try metadata(fd, s)
        guard fstat(fd, &s) == 0, ChangeToken(s) == token, try Metadata.token(path) == token else {
            throw DirlumeError.message("Metadata changed")
        }
        return digest
    }
    private static func metadata(_ fd: Int32, _ s: stat) throws -> String {
        var hash = SHA256()
        hash.update(data: Data("\(s.st_uid):\(s.st_gid):\(s.st_mode):\(s.st_flags)".utf8))
        let size = flistxattr(fd, nil, 0, 0)
        guard size >= 0, size <= 65536 else {
            throw DirlumeError.message("Extended metadata cannot be fully inspected")
        }
        var names = [UInt8](repeating: 0, count: size)
        if size > 0 {
            guard flistxattr(fd, &names, size, 0) == size else {
                throw DirlumeError.message("Extended metadata changed")
            }
        }
        for raw in names.split(separator: 0).sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let name = String(decoding: raw, as: UTF8.self)
            if name == "com.apple.ResourceFork" { continue }
            let n = fgetxattr(fd, name, nil, 0, 0, 0)
            guard n >= 0, n <= 262144 else { throw DirlumeError.message("Extended metadata inspection limit") }
            var data = [UInt8](repeating: 0, count: n)
            if n > 0 {
                guard fgetxattr(fd, name, &data, n, 0, 0) == n else {
                    throw DirlumeError.message("Extended metadata changed")
                }
            }
            hash.update(data: Data(raw))
            hash.update(data: Data([0]))
            hash.update(data: Data(data))
        }
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else {
            // On a valid local descriptor macOS returns ENOENT for no extended ACL.
            // The caller checks fstat and path binding again after this observation.
            guard errno == ENOENT else { throw Metadata.posix("Read ACL") }
            hash.update(data: Data("no-extended-acl".utf8))
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var length = 0
        guard let text = acl_to_text(acl, &length) else { throw Metadata.posix("Read ACL text") }
        defer { acl_free(text) }
        hash.update(data: Data(bytes: text, count: length))
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
public struct DuplicateMember: Codable, Sendable, Identifiable {
    public var entry: FileEntry
    public var content: ContentDigest
    public var id: Int64 { entry.id }
}
public struct DuplicateGroup: Codable, Sendable, Identifiable {
    public var id: String
    public var members: [DuplicateMember]
    public var metadataDiffers: Bool { Set(members.map(\.content.metadataDigest)).count > 1 }
}
public struct DuplicateResult: Codable, Sendable {
    public var groups: [DuplicateGroup]
    public var skipped: [String]
    public var complete: Bool
    public var totalGroups: Int = 0
    public var membersTruncated: Bool = false
}
public enum IndexedDuplicateAnalyzer {
    public static func analyze(store: IndexStore, generation: Int64, cancellation: Cancellation = Cancellation()) throws
        -> DuplicateResult
    {
        try store.prepareDuplicateCandidates(generation: generation)
        var skipped: [String] = []
        var skipCount = 0
        func skip(_ e: FileEntry, _ error: Error) {
            skipCount += 1
            if skipped.count < 200 { skipped.append("\(e.path.display): \(error.localizedDescription)") }
        }
        try collect(
            store: store, generation: generation, stage: "duplicateCandidate", kind: "fingerprint",
            cancellation: cancellation, skip: skip
        ) { e in
            guard try Metadata.token(e.path) == e.token else {
                throw DirlumeError.message("Candidate changed since scan")
            }
            let value = try ContentHasher.fingerprint(e.path, cancellation: cancellation)
            return (value, value)
        }
        try store.prepareFullHashCandidates(generation: generation)
        try collect(
            store: store, generation: generation, stage: "fullCandidate", kind: "digest", cancellation: cancellation,
            skip: skip
        ) { e in
            let content = try ContentHasher.hash(e.path, cancellation: cancellation)
            guard content.token == e.token else { throw DirlumeError.message("Candidate changed since scan") }
            return (content.digest, content)
        }
        var result = try page(store: store, generation: generation)
        result.skipped = skipped
        if skipCount > skipped.count {
            result.skipped.append(
                "\(skipCount-skipped.count) further unresolved candidates; no positive duplicate evidence was stored for these items"
            )
        }
        result.complete = skipCount == 0
        return result
    }
    // One transaction per 256 observations instead of a synchronous commit each.
    // Evidence observed before cancellation or failure is still kept.
    private static func collect<T: Encodable>(
        store: IndexStore, generation: Int64, stage: String, kind: String, cancellation: Cancellation,
        skip: (FileEntry, Error) -> Void, _ observe: (FileEntry) throws -> (String, T)
    ) throws {
        var pending: [(Int64, String, T)] = []
        do {
            try store.walkCandidates(generation: generation, stage: stage, cancellation: cancellation) { e in
                do {
                    let (label, value) = try observe(e)
                    pending.append((e.id, label, value))
                } catch is CancellationError { throw CancellationError() } catch { skip(e, error) }
                if pending.count >= 256 {
                    try store.saveAnalyses(generation: generation, kind: kind, values: pending)
                    pending.removeAll(keepingCapacity: true)
                }
            }
        } catch {
            try? store.saveAnalyses(generation: generation, kind: kind, values: pending)
            throw error
        }
        try store.saveAnalyses(generation: generation, kind: kind, values: pending)
    }
    public static func page(store: IndexStore, generation: Int64, after: String = "") throws -> DuplicateResult {
        let page = try store.duplicateLabels(generation: generation, after: after)
        var groups: [DuplicateGroup] = []
        var truncated = false
        for label in page.labels {
            let members = try store.digestMembers(
                generation: generation, label: label, as: ContentDigest.self, limit: 201)
            if members.count > 200 { truncated = true }
            groups.append(
                DuplicateGroup(
                    id: label, members: members.prefix(200).map { DuplicateMember(entry: $0.0, content: $0.1) }))
        }
        var result = DuplicateResult(groups: groups, skipped: [], complete: true)
        result.totalGroups = page.total
        result.membersTruncated = truncated
        return result
    }
}
extension IndexedDuplicateAnalyzer {
    public static func group(store: IndexStore, generation: Int64, label: String, after: Int64 = 0) throws
        -> DuplicateGroup
    {
        let members = try store.digestMembers(
            generation: generation, label: label, as: ContentDigest.self, after: after, limit: 200)
        return DuplicateGroup(id: label, members: members.map { DuplicateMember(entry: $0.0, content: $0.1) })
    }
}
