// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import Foundation

public enum BoundedRead {
    public static func data(_ path: FilePath, limit: Int = 65536) throws -> Data {
        let t = try Metadata.token(path)
        guard t.kind == .file, !t.dataless, t.size <= limit, t.size >= 0 else {
            throw DirlumeError.message("Inspection requires a local regular file within \(limit) bytes")
        }
        let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK) }
        guard fd >= 0 else { throw Metadata.posix("Read file") }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, ChangeToken(s) == t else {
            throw DirlumeError.message("File changed before inspection")
        }
        // One byte beyond the observed size detects growth without allocating the whole limit for small files.
        let capacity = min(Int(s.st_size) + 1, limit + 1)
        var bytes = [UInt8](repeating: 0, count: capacity)
        var count = 0
        while count < capacity {
            let n = bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress!.advanced(by: count), capacity - count) }
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw Metadata.posix("Read file") }
            if n == 0 { break }
            count += n
        }
        guard count < capacity, fstat(fd, &s) == 0, ChangeToken(s) == t, try Metadata.token(path) == t else {
            throw DirlumeError.message("File changed or inspection budget exceeded")
        }
        return Data(bytes.prefix(count))
    }
}
