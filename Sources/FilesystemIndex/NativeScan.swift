// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import Foundation
import NativeIndex

enum NativeScan {
    static func withRoots<T>(_ roots: [FilePath], _ body: (UnsafePointer<UnsafePointer<CChar>?>, Int) throws -> T)
        rethrows -> T
    {
        let strings = roots.map { path in path.withCString { strdup($0)! } }
        defer { for string in strings { free(string) } }
        let pointers: [UnsafePointer<CChar>?] = strings.map { UnsafePointer($0) }
        return try pointers.withUnsafeBufferPointer { try body($0.baseAddress!, $0.count) }
    }
    /// Session engine label: the collector mode each root will use.
    static func engine(roots: [FilePath], options: ScanOptions) -> String {
        let bulk =
            options.preferNativeBulk ? roots.filter { root in root.withCString { dl_bulk_eligible($0) == 1 } }.count : 0
        let mode =
            bulk == roots.count
            ? "APFS native bulk"
            : bulk == 0 ? "Portable readdir/fstatat" : "APFS native bulk + portable readdir/fstatat"
        return "\(mode) / compact snapshot v2"
    }
    static func scan(
        store: IndexStore, roots: [FilePath], options: ScanOptions, cancellation: Cancellation,
        progress: @escaping @Sendable (ScanProgress) -> Void
    ) throws -> ScanSession {
        guard roots.count <= Int(DL_MAX_ROOTS) else {
            throw DirlumeError.message("Select at most \(DL_MAX_ROOTS) separate roots, or scan a common parent folder")
        }
        guard roots.allSatisfy({ $0.bytes.first == 47 && !$0.bytes.contains(0) }) else {
            throw DirlumeError.message("Scan roots must be absolute paths")
        }
        let run = NativeRun(
            session: try store.begin(
                roots: roots,
                configuration: ScanConfiguration(
                    engine: engine(roots: roots, options: options), maximumWorkers: options.workers,
                    metadataReaders: min(4, options.workers))), roots: roots, options: options,
            cancellation: cancellation,
            progress: progress)
        let first = try store.nextID()
        try FileManager.default.createDirectory(
            at: store.nativeDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = store.nativeDirectory.appendingPathComponent("\(run.session.id).dls")
        var statistics = DLStats()
        var diagnostics = DLScanDiagnostics()
        let flags: UInt32 = options.preferNativeBulk ? 0 : DL_SCAN_PORTABLE
        let error = withRoots(roots) { pointers, count in
            dl_scan(
                pointers, count, destination.path, run.session.id, first, Int32(options.workers), flags,
                options.progressInterval, options.checkpointInterval,
                { context, statistics, stage, elapsed, paths, count in
                    guard let context, let statistics else { return 1 }
                    let run = Unmanaged<NativeRun>.fromOpaque(context).takeUnretainedValue()
                    let active = (0..<count).compactMap { index -> FilePath? in
                        guard let path = paths?[index] else { return nil }
                        return FilePath(bytes: Data(bytes: path, count: strlen(path)))
                    }
                    run.publish(statistics.pointee, stage: stage, elapsed: elapsed, paths: active)
                    return run.cancellation.isCancelled ? 1 : 0
                }, Unmanaged.passUnretained(run).toOpaque(), &statistics, &diagnostics)
        }
        run.apply(statistics)
        run.session.state = error != 0 ? .failed : statistics.cancelled != 0 ? .cancelled : .completed
        run.session.finished = Date()
        let checkpointError =
            diagnostics.checkpoint_error == 0
            ? nil
            : String(cString: strerror(diagnostics.checkpoint_error))
        run.session.performance = ScanPerformance(
            checkpointCount: diagnostics.checkpoint_count, checkpointBytes: diagnostics.checkpoint_bytes,
            checkpointSeconds: diagnostics.checkpoint_seconds, enumerationSeconds: diagnostics.enumeration_seconds,
            aggregationSeconds: diagnostics.aggregation_seconds, indexSeconds: diagnostics.index_seconds,
            persistenceSeconds: diagnostics.persistence_seconds, checkpointError: checkpointError)
        if let checkpointError {
            run.session.recoveryNote =
                "Recovery checkpoint unavailable: \(checkpointError). Periodic recovery saves stopped; collection continued."
        }
        if error == 0 {
            for suffix in [".checkpoint", ".checkpoint-next"] {
                _ = (destination.path + suffix).withCString { unlink($0) }
            }
        }
        try store.save(run.session)
        run.publish(
            statistics, stage: DL_STAGE_FINISHED, elapsed: ProcessInfo.processInfo.systemUptime - run.started, paths: []
        )
        if error != 0 { throw DirlumeError.message("Native scan: \(String(cString: strerror(error))) (\(error))") }
        return run.session
    }
    static func statistics(_ native: DLStats) -> ScanStatistics {
        var stats = ScanStatistics()
        stats.files = Int64(native.files)
        stats.directories = Int64(native.directories)
        stats.otherItems = Int64(native.other)
        stats.logicalBytes = Int64(native.logical)
        stats.allocatedBytes = Int64(native.allocated)
        stats.dataBytes = Int64(native.data)
        stats.filesystemBoundaries = Int64(native.boundaries)
        stats.cloudItems = Int64(native.cloud)
        stats.unmeasuredFiles = Int64(native.unmeasured)
        stats.totalsFinalized = native.finalized != 0
        stats.uniqueFiles = native.finalized != 0 ? Int64(native.unique_files) : nil
        return stats
    }
    static func decode(_ data: Data) -> FileEntry? {
        var row = DLRow()
        guard data.withUnsafeBytes({ dl_decode_row($0.baseAddress, $0.count, &row) }) == 1 else { return nil }
        let path = FilePath(bytes: data.suffix(Int(row.path_length)))
        let r = row.record
        var token: ChangeToken?
        if r.valid & DL_VALID_TOKEN != 0 {
            var native = stat()
            native.st_dev = Int32(clamping: r.device)
            native.st_ino = r.inode
            native.st_mode = r.mode
            native.st_nlink = UInt16(clamping: r.links)
            native.st_size = r.size
            native.st_mtimespec = timespec(tv_sec: Int(r.modified_sec), tv_nsec: Int(r.modified_nsec))
            native.st_ctimespec = timespec(tv_sec: Int(r.changed_sec), tv_nsec: Int(r.changed_nsec))
            native.st_flags = r.flags
            token = ChangeToken(native)
        }
        var entry = FileEntry(path: path, depth: Int(r.depth), token: token)
        entry.id = row.id
        entry.generation = row.generation
        entry.parentID = row.parent_id == 0 ? nil : row.parent_id
        entry.kind =
            switch r.kind {
            case DL_KIND_FILE: .file
            case DL_KIND_DIR: .directory
            case DL_KIND_SYMLINK: .symlink
            default: .other
            }
        entry.logical = r.valid & DL_VALID_LOGICAL != 0 ? r.logical : nil
        entry.allocated = r.valid & DL_VALID_ALLOCATED != 0 ? r.allocated : nil
        entry.dataFork = r.valid & DL_VALID_DATA != 0 ? r.data : nil
        entry.dataAllocated = r.valid & DL_VALID_DATA_ALLOCATED != 0 ? r.data_allocated : nil
        entry.observedAt = Date(timeIntervalSince1970: r.observed)
        entry.metadataDetailsComplete = false
        let filesystem = withUnsafePointer(to: &row.filesystem) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(DL_FILESYSTEM_NAME)) { String(cString: $0) }
        }
        entry.measurementSource =
            filesystem == "apfs"
            ? "Darwin getattrlistbulk mask-validated all-fork logical/allocation, data-fork measures and change token; exceptional entries use lstat/getattrlist"
            : "Darwin readdir with fstatat/getattrlistat mask-validated all-fork logical/allocation, data-fork measures and change token"
        if let message = dl_error_message(r.disposition) {
            entry.error =
                String(cString: message)
                + (r.error > 0 ? ": " + String(cString: strerror(Int32(clamping: r.error))) : "")
        }
        if r.disposition == DL_SKIP_FILESYSTEM { entry.scanSkipReason = .filesystemBoundary }
        if entry.scanSkipReason == nil {
            entry.filesystem = filesystem.isEmpty ? nil : filesystem
            let uuid = withUnsafePointer(to: &row.volume_uuid) {
                $0.withMemoryRebound(to: CChar.self, capacity: 37) { String(cString: $0) }
            }
            if uuid != "00000000-0000-0000-0000-000000000000" { entry.volumeUUID = uuid }
        }
        entry.fileCount = Int64(r.file_count)
        entry.unknownCount = Int64(r.unknown_count)
        entry.ownsObject = r.owner != 0
        return entry
    }
}

private final class NativeRun {
    var session: ScanSession
    let roots: [FilePath]
    let options: ScanOptions
    let cancellation: Cancellation
    let progress: @Sendable (ScanProgress) -> Void
    let started = ProcessInfo.processInfo.systemUptime
    private var lastTime: Double = 0
    private var lastEntries: Int64 = 0
    private var rate: Double = 0
    init(
        session: ScanSession, roots: [FilePath], options: ScanOptions, cancellation: Cancellation,
        progress: @escaping @Sendable (ScanProgress) -> Void
    ) {
        self.session = session
        self.roots = roots
        self.options = options
        self.cancellation = cancellation
        self.progress = progress
    }
    func apply(_ native: DLStats) {
        let stats = NativeScan.statistics(native)
        session.statistics = stats
        session.entries = Int64(native.entries)
        session.errors = Int64(native.errors)
    }
    func publish(_ native: DLStats, stage: Int32, elapsed: Double, paths: [FilePath]) {
        apply(native)
        if elapsed - lastTime >= 0.5 {
            rate = Double(session.entries - lastEntries) / (elapsed - lastTime)
            lastTime = elapsed
            lastEntries = session.entries
        }
        let phase: ScanPhase
        let detail: String
        switch stage {
        case DL_STAGE_CHECKPOINT_FAILED:
            (phase, detail) = (.scanning, "Recovery checkpoint unavailable · scan continues")
        case DL_STAGE_CHECKPOINT: (phase, detail) = (.scanning, "Saving recoverable scan progress")
        case DL_STAGE_HARD_LINKS: (phase, detail) = (.finalizing, "Reconciling hard links")
        case DL_STAGE_TOTALS: (phase, detail) = (.finalizing, "Summing directory totals")
        case DL_STAGE_FINISHED:
            phase = .finished
            detail =
                session.state == .completed
                ? "Completed" : session.state == .cancelled ? "Cancelled · totals remain provisional" : "Scan failed"
        default: (phase, detail) = (.scanning, "Scanning")
        }
        progress(
            ScanProgress(
                session: session, current: paths.first ?? roots[0], phase: phase, detail: detail, elapsed: elapsed,
                observedUptime: ProcessInfo.processInfo.systemUptime, itemsPerSecond: rate,
                workers: min(options.workers, 4),
                activePaths: paths))
    }
}
