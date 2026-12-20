// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation

struct Fixture {
    let root: URL
    init() throws {
        root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("Dirlume-Test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func path(_ name: String) -> FilePath { FilePath(root.appendingPathComponent(name)) }
    @discardableResult func file(_ name: String, _ text: String = "fixture") throws -> FilePath {
        let path = path(name)
        try FileManager.default.createDirectory(
            at: path.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: path.url)
        return path
    }
    func directory(_ name: String) throws -> FilePath {
        let p = path(name)
        try FileManager.default.createDirectory(at: p.url, withIntermediateDirectories: true)
        return p
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
    func store() throws -> IndexStore { try IndexStore(path: root.appendingPathComponent("state/index.sqlite")) }
}

/// Restoring an item already moved to `~/.Trash` requires macOS TCC permission to open `~/.Trash`.
var hasTrashReadAccess: Bool {
    let trash = FilePath(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
    guard let fd = try? Metadata.openDirectory(trash) else { return false }
    close(fd)
    return true
}

func fork(_ path: FilePath, _ bytes: String) throws {
    let data = Data(bytes.utf8)
    let code = data.withUnsafeBytes { b in
        path.withCString { setxattr($0, "com.apple.ResourceFork", b.baseAddress, data.count, 0, 0) }
    }
    guard code == 0 else { throw Metadata.posix("Set fixture fork") }
}

func resourceFork(_ path: FilePath) throws -> Data {
    try path.withCString { name in
        let length = getxattr(name, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW)
        guard length >= 0 else { throw Metadata.posix("Read fixture fork") }
        var bytes = [UInt8](repeating: 0, count: length)
        guard getxattr(name, "com.apple.ResourceFork", &bytes, length, 0, XATTR_NOFOLLOW) == length else {
            throw Metadata.posix("Read fixture fork")
        }
        return Data(bytes)
    }
}
func entry(_ path: FilePath) throws -> FileEntry {
    var e = try Metadata.observe(path)
    e.generation = 1
    e.logicalTotal = e.logical ?? 0
    e.allocatedTotal = e.allocated ?? 0
    return e
}
