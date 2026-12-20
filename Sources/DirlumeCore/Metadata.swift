// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import Foundation

/// Scan-local observations only. Actions always request fresh volume evidence.
/// A new scan gets a new context, so device identifiers never outlive the scan.
public final class MetadataContext: @unchecked Sendable {
    fileprivate struct Volume {
        var uuid: String?
        var filesystem: String?
    }
    private let lock = NSLock()
    private var volumes: [Int64: Volume] = [:]
    public init() {}
    fileprivate func volume(device: Int64, load: () -> Volume) -> Volume {
        lock.withLock {
            if let value = volumes[device] { return value }
            let value = load()
            volumes[device] = value
            return value
        }
    }
}

public enum Metadata {
    public static func token(_ path: FilePath) throws -> ChangeToken {
        var s = stat()
        guard path.withCString({ lstat($0, &s) }) == 0 else { throw posix("Read metadata") }
        return ChangeToken(s)
    }
    public static func observe(
        _ path: FilePath, depth: Int = 0, context: MetadataContext? = nil, expectedDevice: Int64? = nil
    ) throws -> FileEntry {
        let t = try token(path)
        var entry = FileEntry(path: path, depth: depth, token: t)
        if let expectedDevice, t.device != expectedDevice {
            // Decide scope before all-fork, provider or volume queries against a
            // foreign filesystem. Selecting that volume as a root remains explicit.
            entry.scanSkipReason = .filesystemBoundary
            entry.error = "Filesystem boundary; select this volume explicitly to scan it"
            return entry
        }
        if t.kind == .file {
            entry.dataFork = t.size
            entry.measurementSource =
                "Darwin lstat data-fork length; Darwin getattrlist mask-validated all-fork logical/allocation and data-fork allocation"
            // Native, mask-validated all-fork measures preserve raw path bytes and
            // never substitute data-fork allocation for total allocation.
            var request = attrlist()
            request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            request.commonattr = UInt32(ATTR_CMN_RETURNED_ATTRS)
            request.fileattr = UInt32(
                ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH | ATTR_FILE_DATAALLOCSIZE)
            var buffer = [UInt8](repeating: 0, count: 128)
            let result = path.withCString { getattrlist($0, &request, &buffer, buffer.count, UInt32(FSOPT_NOFOLLOW)) }
            if result == 0 {
                buffer.withUnsafeBytes { data in
                    let length = Int(data.loadUnaligned(as: UInt32.self))
                    if length >= 24 && length <= data.count {
                        let returned = data.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
                        var offset = 24
                        for bit in [
                            UInt32(ATTR_FILE_TOTALSIZE), UInt32(ATTR_FILE_ALLOCSIZE), UInt32(ATTR_FILE_DATALENGTH),
                            UInt32(ATTR_FILE_DATAALLOCSIZE),
                        ] where returned.fileattr & bit != 0 {
                            guard offset + 8 <= length else { return }
                            let value = data.loadUnaligned(fromByteOffset: offset, as: Int64.self)
                            offset += 8
                            if value < 0 { continue }
                            switch bit {
                            case UInt32(ATTR_FILE_TOTALSIZE): entry.logical = value
                            case UInt32(ATTR_FILE_ALLOCSIZE): entry.allocated = value
                            case UInt32(ATTR_FILE_DATALENGTH): entry.dataFork = value
                            default: entry.dataAllocated = value
                            }
                        }
                    }
                }
            }
            if entry.logical == nil || entry.allocated == nil {
                entry.error = "Total-file measure unavailable; data-fork values remain separate"
            }
        }
        if t.kind != .symlink {
            let trigger = try? path.url.resourceValues(forKeys: [.isMountTriggerKey]).isMountTrigger
            if trigger == true {
                entry.error = "Mount trigger skipped; implicit mounting is disabled"
                return entry
            }
            if let v = try? path.url.resourceValues(forKeys: [
                .isPackageKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
            ]) {
                entry.package = v.isPackage ?? false
                entry.cloud =
                    t.dataless || (v.isUbiquitousItem == true && v.ubiquitousItemDownloadingStatus != .current)
            }
            let load = {
                let uuid = try? path.url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
                var fs = statfs()
                var filesystem: String?
                if path.withCString({ statfs($0, &fs) }) == 0 {
                    filesystem = withUnsafeBytes(of: fs.f_fstypename) {
                        String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
                    }
                }
                return MetadataContext.Volume(uuid: uuid, filesystem: filesystem)
            }
            let volume = context?.volume(device: t.device, load: load) ?? load()
            entry.volumeUUID = volume.uuid
            entry.filesystem = volume.filesystem
        }
        return entry
    }
    /// Names other than `.`/`..`; throws instead of returning a truncated listing beyond `limit`.
    public static func names(_ path: FilePath, cancellation: Cancellation = Cancellation(), limit: Int = 10000) throws
        -> [Data]
    {
        let result = try listing(path, cancellation: cancellation, limit: limit)
        guard result.complete else { throw DirlumeError.message("Directory exceeds \(limit) entries") }
        return result.names
    }
    /// At most `limit` names; `complete` is false when further entries remain unread.
    public static func listing(_ path: FilePath, cancellation: Cancellation = Cancellation(), limit: Int) throws
        -> (names: [Data], complete: Bool)
    {
        let fd = path.withCString { open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_NONBLOCK) }
        guard fd >= 0 else { throw posix("Open directory") }
        guard let dir = fdopendir(fd) else {
            close(fd)
            throw posix("Enumerate directory")
        }
        defer { closedir(dir) }
        var result: [Data] = []
        errno = 0
        while let p = readdir(dir) {
            try cancellation.check()
            let count = Int(p.pointee.d_namlen)
            let name = withUnsafeBytes(of: p.pointee.d_name) { Data($0.prefix(count)) }
            if name != Data([46]) && name != Data([46, 46]) {
                if result.count >= limit { return (result, false) }
                result.append(name)
            }
            errno = 0
        }
        guard errno == 0 else { throw posix("Read directory") }
        return (result, true)
    }
    /// Open every component with O_NOFOLLOW_ANY. Used before content reads and mutation.
    public static func openDirectory(_ path: FilePath) throws -> Int32 {
        let fd = path.withCString { open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_NONBLOCK) }
        guard fd >= 0 else { throw posix("Open anchored directory") }
        return fd
    }
    public static func posix(_ operation: String) -> DirlumeError {
        .message("\(operation): \(String(cString: strerror(errno))) (\(errno))")
    }
}
