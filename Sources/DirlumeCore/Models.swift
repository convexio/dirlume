// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import Foundation

public enum DirlumeError: Error, LocalizedError, Sendable {
    case message(String)
    public var errorDescription: String? { if case .message(let s) = self { s } else { "Dirlume error" } }
}

/// A filesystem path is bytes. Swift canonical String equality is never used for identity.
public struct FilePath: Codable, Hashable, Sendable, Comparable, Identifiable {
    public let bytes: Data
    public var id: Data { bytes }
    public init(bytes: Data) {
        // Data slices retain their original indices (native row paths are suffixes).
        // Path operations use byte offsets, so own a zero-based representation.
        self.bytes = bytes.withUnsafeBytes { Data($0) }
    }
    public init(_ url: URL) {
        self.bytes = url.withUnsafeFileSystemRepresentation { p in Data(bytes: p!, count: strlen(p!)) }
    }
    public init(_ path: String) {
        let absolute = path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
        var parts: [Substring] = []
        for part in absolute.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                if !parts.isEmpty { parts.removeLast() }
                continue
            }
            parts.append(part)
        }
        bytes = Data(("/" + parts.joined(separator: "/")).utf8)
    }
    public var display: String { String(decoding: bytes, as: UTF8.self) }
    public var lossless: Bool { Data(display.utf8) == bytes }
    public var url: URL {
        withCString { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: false, relativeTo: nil) }
    }
    public func withCString<T>(_ body: (UnsafePointer<CChar>) throws -> T) rethrows -> T {
        try (Array(bytes) + [0]).withUnsafeBytes { try body($0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
    }
    public var name: String { String(decoding: bytes.split(separator: 47).last ?? bytes[...], as: UTF8.self) }
    public var parent: FilePath {
        guard let i = bytes.lastIndex(of: 47), i > 0 else { return FilePath(bytes: Data([47])) }
        return FilePath(bytes: bytes.prefix(i))
    }
    public func appending(_ name: Data) -> FilePath {
        FilePath(bytes: bytes + (bytes.last == 47 ? Data() : Data([47])) + name)
    }
    public func appending(_ name: String) -> FilePath { appending(Data(name.utf8)) }
    public func contains(_ other: FilePath) -> Bool {
        self == other || other.bytes.starts(with: bytes + (bytes.last == 47 ? Data() : Data([47])))
    }
    public static func < (a: Self, b: Self) -> Bool { a.bytes.lexicographicallyPrecedes(b.bytes) }
}

public final class Cancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    public init() {}
    public func cancel() { lock.withLock { stopped = true } }
    public var isCancelled: Bool { lock.withLock { stopped } }
    public func check() throws { if isCancelled || Task.isCancelled { throw CancellationError() } }
}

public enum EntryKind: String, Codable, Sendable { case file, directory, symlink, other }
public enum ScanState: String, Codable, Sendable { case running, completed, cancelled, failed, interrupted, stale }
public enum ByteMeasure: String, Codable, CaseIterable, Sendable { case logical, allocated, dataFork }
public enum ScanSkipReason: String, Codable, Sendable { case filesystemBoundary }
public struct ChangeToken: Codable, Equatable, Sendable {
    public var device: Int64, inode: UInt64, mode: UInt16, links: UInt16
    public var size: Int64, modifiedSeconds: Int64, modifiedNanos: Int64, changedSeconds: Int64, changedNanos: Int64
    public var flags: UInt32
    public init(_ s: stat) {
        device = Int64(s.st_dev)
        inode = UInt64(s.st_ino)
        mode = UInt16(s.st_mode)
        links = UInt16(s.st_nlink)
        size = s.st_size
        modifiedSeconds = Int64(s.st_mtimespec.tv_sec)
        modifiedNanos = Int64(s.st_mtimespec.tv_nsec)
        changedSeconds = Int64(s.st_ctimespec.tv_sec)
        changedNanos = Int64(s.st_ctimespec.tv_nsec)
        flags = s.st_flags
    }
    public var objectKey: String { "\(device):\(inode)" }
    public var kind: EntryKind {
        switch mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .directory
        case S_IFLNK: .symlink
        default: .other
        }
    }
    public var dataless: Bool { flags & UInt32(SF_DATALESS) != 0 }
    public var modified: Date { Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanos) / 1e9) }
    public func sameObject(_ b: Self) -> Bool { device == b.device && inode == b.inode && mode == b.mode }
    /// rename changes ctime; every other captured precondition is checked separately.
    public func stableAcrossRename(_ b: Self) -> Bool {
        sameObject(b) && links == b.links && size == b.size && flags == b.flags && modifiedSeconds == b.modifiedSeconds
            && modifiedNanos == b.modifiedNanos
    }
}

public struct FileEntry: Codable, Sendable, Identifiable {
    public var id: Int64 = 0
    public var generation: Int64 = 0
    public var parentID: Int64?
    public var path: FilePath
    public var rawName: Data
    public var depth: Int
    public var token: ChangeToken?
    public var kind: EntryKind
    public var logical: Int64?, allocated: Int64?, dataFork: Int64?, dataAllocated: Int64?
    public var measurementSource: String?
    public var volumeUUID: String?
    public var filesystem: String?
    public var package: Bool
    public var cloud: Bool
    public var error: String?
    public var scanSkipReason: ScanSkipReason?
    /// Native scans capture disk measures/tokens in bulk. Package/provider URL
    /// details may be refreshed separately; absent means the legacy full observer.
    public var metadataDetailsComplete: Bool?
    public var observedAt: Date
    public var logicalTotal: Int64 = 0, allocatedTotal: Int64 = 0, dataTotal: Int64 = 0
    public var fileCount: Int64 = 0, unknownCount: Int64 = 0
    public var ownsObject: Bool = true
    public init(path: FilePath, depth: Int = 0, token: ChangeToken? = nil, error: String? = nil) {
        self.path = path
        self.depth = depth
        self.token = token
        self.error = error
        rawName = Data(path.bytes.split(separator: 47).last ?? path.bytes[...])
        kind = token?.kind ?? .other
        package = false
        cloud = token?.dataless ?? false
        observedAt = Date()
    }
    public var name: String { String(decoding: rawName, as: UTF8.self) }
    public func bytes(_ measure: ByteMeasure) -> Int64 {
        switch measure {
        case .logical: logicalTotal
        case .allocated: allocatedTotal
        case .dataFork: dataTotal
        }
    }
}
public struct ScanSession: Codable, Sendable, Identifiable {
    public var id: Int64
    public var roots: [FilePath]
    public var bootSession: String?
    public var started: Date
    public var finished: Date?
    public var state: ScanState
    public var entries: Int64
    public var errors: Int64
    /// Optional so indexes written before scan telemetry remain readable.
    public var statistics: ScanStatistics?
    public var configuration: ScanConfiguration?
    public var recoveryNote: String?
    public var performance: ScanPerformance?
    public init(
        id: Int64 = 0, roots: [FilePath], started: Date = Date(), state: ScanState = .running, entries: Int64 = 0,
        errors: Int64 = 0
    ) {
        self.id = id
        self.roots = roots
        self.bootSession = SystemIdentity.bootSession
        self.started = started
        self.state = state
        self.entries = entries
        self.errors = errors
    }
}
public struct ScanPerformance: Codable, Sendable {
    public var checkpointCount: UInt64
    public var checkpointBytes: UInt64
    public var checkpointSeconds: Double
    public var enumerationSeconds: Double
    public var aggregationSeconds: Double
    public var indexSeconds: Double
    public var persistenceSeconds: Double
    public var checkpointError: String?
    public init(
        checkpointCount: UInt64, checkpointBytes: UInt64, checkpointSeconds: Double,
        enumerationSeconds: Double, aggregationSeconds: Double, indexSeconds: Double,
        persistenceSeconds: Double, checkpointError: String? = nil
    ) {
        self.checkpointCount = checkpointCount
        self.checkpointBytes = checkpointBytes
        self.checkpointSeconds = checkpointSeconds
        self.enumerationSeconds = enumerationSeconds
        self.aggregationSeconds = aggregationSeconds
        self.indexSeconds = indexSeconds
        self.persistenceSeconds = persistenceSeconds
        self.checkpointError = checkpointError
    }
}
public struct ScanConfiguration: Codable, Sendable {
    public var engine: String
    public var maximumWorkers: Int
    public var metadataReaders: Int
    public init(engine: String, maximumWorkers: Int, metadataReaders: Int) {
        self.engine = engine
        self.maximumWorkers = maximumWorkers
        self.metadataReaders = metadataReaders
    }
}
/// File/folder counts are path occurrences. Byte totals are provisional until
/// hard-link attribution and directory aggregation have both completed.
public struct ScanStatistics: Codable, Sendable, Equatable {
    public var files: Int64 = 0
    public var directories: Int64 = 0
    public var otherItems: Int64 = 0
    public var logicalBytes: Int64 = 0
    public var allocatedBytes: Int64 = 0
    public var dataBytes: Int64 = 0
    public var unmeasuredFiles: Int64 = 0
    public var filesystemBoundaries: Int64 = 0
    public var cloudItems: Int64 = 0
    public var totalsFinalized = false
    public var uniqueFiles: Int64?
    public init() {}
    public mutating func merge(_ other: ScanStatistics) {
        files += other.files
        directories += other.directories
        otherItems += other.otherItems
        logicalBytes += other.logicalBytes
        allocatedBytes += other.allocatedBytes
        dataBytes += other.dataBytes
        unmeasuredFiles += other.unmeasuredFiles
        filesystemBoundaries += other.filesystemBoundaries
        cloudItems += other.cloudItems
    }
}
public enum PolicyState: String, Codable, Sendable { case eligible, excluded, outsideScope, unknown }
public struct PolicyEvidence: Codable, Sendable {
    public var state: PolicyState
    public var reason: String
    public var adapter: String
    public var collected: Date
    public init(_ state: PolicyState, _ reason: String, adapter: String = "TimeMachine-native-v1") {
        self.state = state
        self.reason = reason
        self.adapter = adapter
        collected = Date()
    }
}
public enum ByteSize {
    public static func parse(_ input: String) throws -> Int64 {
        let suffixes: [(String, Int64)] = [("t", 1 << 40), ("g", 1 << 30), ("m", 1 << 20), ("k", 1 << 10)]
        var s = input.trimmingCharacters(in: .whitespaces).lowercased()
        var multiplier: Int64 = 1
        for (suffix, n) in suffixes where s.hasSuffix(suffix) {
            multiplier = n
            s.removeLast()
            break
        }
        guard let n = Int64(s), n >= 0, !n.multipliedReportingOverflow(by: multiplier).overflow else {
            throw DirlumeError.message("Invalid file-size limit")
        }
        return n * multiplier
    }
}
public enum Confidence: String, Codable, Sendable { case high, medium, low }
public struct Versions: Codable, Sendable {
    public var app = "1.0.0", index = 3, report = 1, content = "dirlume-forks-v1"
    /// The loaded rule pack's `pack_version`; `Versions.current` (Classification) supplies the bundled value.
    public var rules: String
    public init(rules: String) { self.rules = rules }
}
/// Stable names for persisted analysis rows shared by the app, CLI and reports.
public enum AnalysisKind {
    public static let policy = "policy"
}
/// CACHEDIR.TAG (https://bford.info/cachedir/) declaration file and its required signature prefix.
public enum CacheDirectoryTag {
    public static let name = "CACHEDIR.TAG"
    public static let signature = Data("Signature: 8a477f597d28d172789f06886806bc55".utf8)
}
public enum ShellQuoting {
    /// POSIX single-quoted word; only for inert, copyable command text.
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
public enum Codec {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return e
    }
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
public func normalizedRoots(_ roots: [FilePath]) -> [FilePath] {
    var result: [FilePath] = []
    for root in Set(roots).sorted() where !result.contains(where: { $0.contains(root) }) { result.append(root) }
    return result
}

public enum SystemIdentity {
    public static var bootSession: String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0, size < 4096 else {
            return "unavailable"
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "unavailable" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
