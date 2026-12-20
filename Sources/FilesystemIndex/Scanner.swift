// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import Foundation

public struct ScanOptions: Sendable {
    public static var automaticWorkers: Int { max(1, min(8, ProcessInfo.processInfo.activeProcessorCount)) }
    public let workers: Int
    public let progressInterval: TimeInterval
    /// False forces the portable readdir collector even on local APFS.
    public let preferNativeBulk: Bool
    public let checkpointInterval: TimeInterval
    public init(
        workers: Int = 0, progressInterval: TimeInterval = 0.15, preferNativeBulk: Bool = true,
        checkpointInterval: TimeInterval = 60
    ) {
        self.workers = workers == 0 ? Self.automaticWorkers : max(1, min(32, workers))
        self.progressInterval = max(0, min(2, progressInterval))
        self.preferNativeBulk = preferNativeBulk
        self.checkpointInterval = checkpointInterval == 0 ? 0 : max(0.01, min(3600, checkpointInterval))
    }
}
public enum ScanPhase: String, Sendable { case scanning, finalizing, finished }
public struct ScanProgress: Sendable {
    public var session: ScanSession
    public var current: FilePath
    public var phase: ScanPhase
    public var detail: String
    public var elapsed: TimeInterval
    public var observedUptime: TimeInterval
    public var itemsPerSecond: Double
    public var workers: Int
    public var activePaths: [FilePath]
}

/// Every scan runs the native collector and publishes a compact snapshot. Local
/// APFS roots are enumerated with getattrlistbulk; any other root (or every root
/// when `preferNativeBulk` is false) with readdir + fstatat/getattrlistat.
public struct FilesystemScanner: Sendable {
    public let store: IndexStore
    public init(store: IndexStore) { self.store = store }
    public func scan(
        roots: [FilePath], options: ScanOptions = ScanOptions(), cancellation: Cancellation = Cancellation(),
        progress: @escaping @Sendable (ScanProgress) -> Void = { _ in }
    ) throws -> ScanSession {
        let roots = normalizedRoots(roots)
        guard !roots.isEmpty else { throw DirlumeError.message("Select at least one root") }
        let lease = try store.acquireScanLease()
        defer {
            flock(lease, LOCK_UN)
            close(lease)
        }
        try store.recoverInterruptedScans()
        return try NativeScan.scan(
            store: store, roots: roots, options: options, cancellation: cancellation, progress: progress)
    }
}
