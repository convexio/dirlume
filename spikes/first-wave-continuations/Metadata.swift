// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation
import Darwin
import CryptoKit

// Experiment inputs are newly created caller-owned disposable filesystem images.
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let fm = FileManager.default
guard root.lastPathComponent == "Dirlume-Continuation-Fixture", !fm.fileExists(atPath: root.path) else {
    fatalError("Refusing existing or unexpected fixture root")
}
try fm.createDirectory(at: root, withIntermediateDirectories: false)
func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
func errorValue(_ result: Int32) -> [String: Any] { ["result": result, "errno": result < 0 ? errno : 0] }
func create(_ name: String, data: Data = Data("abc".utf8)) -> [String: Any] {
    let path = root.path + "/" + name
    let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    let failure = fd < 0 ? errno : 0
    var written = -1
    if fd >= 0 {
        written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }
    var s = stat()
    let statResult = lstat(path, &s)
    return ["created": fd >= 0, "errno": failure, "bytesWritten": written,
            "inode": statResult == 0 ? s.st_ino as Any : NSNull(), "nameUTF8": hex(name.utf8)]
}
func metadata(_ name: String) -> [String: Any] {
    let url = root.appendingPathComponent(name)
    var s = stat()
    let statResult = lstat(url.path, &s)
    var result: [String: Any] = ["statResult": statResult, "statErrno": statResult < 0 ? errno : 0]
    if statResult == 0 {
        result["dataLength"] = s.st_size
        result["reportedBlockAllocation"] = s.st_blocks * 512
        result["mode"] = Int(s.st_mode)
        result["links"] = Int(s.st_nlink)
    }
    do {
        let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [
            .fileSizeKey, .fileAllocatedSizeKey, .totalFileSizeKey, .totalFileAllocatedSizeKey,
            .isSparseKey, .fileResourceIdentifierKey])
        result["fileSize"] = values.fileSize as Any? ?? NSNull()
        result["fileAllocatedSize"] = values.fileAllocatedSize as Any? ?? NSNull()
        result["totalFileSize"] = values.totalFileSize as Any? ?? NSNull()
        result["totalFileAllocatedSize"] = values.totalFileAllocatedSize as Any? ?? NSNull()
        result["isSparse"] = values.isSparse as Any? ?? NSNull()
        result["resourceIDAvailable"] = values.fileResourceIdentifier != nil
    } catch {
        let error = error as NSError
        result["resourceError"] = ["domain": error.domain, "code": error.code]
    }
    return result
}
func rawNames() -> [String] {
    guard let directory = opendir(root.path) else { return [] }
    defer { closedir(directory) }
    var names: [String] = []
    while let pointer = readdir(directory) {
        var entry = pointer.pointee
        let length = Int(entry.d_namlen)
        let bytes = withUnsafeBytes(of: &entry.d_name) { Array($0.prefix(length)) }
        let encoded = hex(bytes)
        if encoded != "2e" && encoded != "2e2e" { names.append(encoded) }
    }
    return names.sorted()
}
let caseFirst = create("Case.txt")
let caseSecond = create("case.txt")
let composed = "\u{00e9}.txt"
let decomposed = "e\u{0301}.txt"
let unicodeFirst = create(composed)
let unicodeSecond = create(decomposed)
_ = create("fork.bin")
let fork = root.appendingPathComponent("fork.bin")
let forkBytes = Data(repeating: 0x52, count: 8192)
let forkSet = forkBytes.withUnsafeBytes { setxattr(fork.path, "com.apple.ResourceFork", $0.baseAddress, $0.count, 0, 0) }
let forkErr = forkSet < 0 ? errno : 0
let forkLength = getxattr(fork.path, "com.apple.ResourceFork", nil, 0, 0, 0)
let metadataBytes = Data("owned-metadata".utf8)
let attrSet = metadataBytes.withUnsafeBytes { setxattr(fork.path, "org.dirlume.continuation", $0.baseAddress, $0.count, 0, 0) }
let attrErr = attrSet < 0 ? errno : 0
let attrLength = getxattr(fork.path, "org.dirlume.continuation", nil, 0, 0, 0)
let hardlink = link(fork.path, root.appendingPathComponent("hardlink.bin").path)
let hardlinkErr = hardlink < 0 ? errno : 0
let symlink = Darwin.symlink("fork.bin", root.appendingPathComponent("symlink.bin").path)
let symlinkErr = symlink < 0 ? errno : 0
let cloned = clonefile(fork.path, root.appendingPathComponent("clone.bin").path, 0)
let cloneErr = cloned < 0 ? errno : 0
let sparsePath = root.appendingPathComponent("sparse.bin")
let sparseFD = open(sparsePath.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
guard sparseFD >= 0 else { fatalError("Cannot create owned sparse fixture") }
let truncateResult = ftruncate(sparseFD, 16 * 1024 * 1024)
var byte: UInt8 = 0x53
let first = pwrite(sparseFD, &byte, 1, 0)
let last = pwrite(sparseFD, &byte, 1, 16 * 1024 * 1024 - 1)
close(sparseFD)
var fs = statfs()
guard statfs(root.path, &fs) == 0 else { fatalError("Cannot inspect fixture filesystem") }
let filesystem = withUnsafePointer(to: &fs.f_fstypename) {
    $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) }
}
let capabilities = try root.resourceValues(forKeys: [
    .volumeSupportsCaseSensitiveNamesKey, .volumeSupportsHardLinksKey, .volumeSupportsSymbolicLinksKey,
    .volumeSupportsSparseFilesKey, .volumeSupportsPersistentIDsKey, .volumeSupportsExtendedSecurityKey])
let names = try fm.contentsOfDirectory(atPath: root.path)
let foundationNames = names.map { hex($0.utf8) }.sorted()
let nativeNames = rawNames()
let report: [String: Any] = [
    "filesystem": filesystem, "euidIsRoot": geteuid() == 0,
    "case": ["first": caseFirst, "second": caseSecond],
    "unicode": ["first": unicodeFirst, "second": unicodeSecond,
                "swiftStringsCompareEqual": composed == decomposed, "utf8BytesDiffer": Array(composed.utf8) != Array(decomposed.utf8)],
    "capabilities": [
        "caseSensitiveNames": capabilities.volumeSupportsCaseSensitiveNames as Any? ?? NSNull(),
        "hardLinks": capabilities.volumeSupportsHardLinks as Any? ?? NSNull(),
        "symbolicLinks": capabilities.volumeSupportsSymbolicLinks as Any? ?? NSNull(),
        "sparseFiles": capabilities.volumeSupportsSparseFiles as Any? ?? NSNull(),
        "persistentIDs": capabilities.volumeSupportsPersistentIDs as Any? ?? NSNull(),
        "extendedSecurity": capabilities.volumeSupportsExtendedSecurity as Any? ?? NSNull()],
    "resourceFork": ["setResult": forkSet, "errno": forkErr, "readLength": forkLength],
    "customXattr": ["setResult": attrSet, "errno": attrErr, "readLength": attrLength],
    "hardLink": ["result": hardlink, "errno": hardlinkErr],
    "symlink": ["result": symlink, "errno": symlinkErr],
    "clone": ["result": cloned, "errno": cloneErr],
    "sparseCreation": ["truncateResult": truncateResult, "firstWrite": first, "lastWrite": last],
    "forkMetadata": metadata("fork.bin"), "sparseMetadata": metadata("sparse.bin"),
    "entriesUTF8Hex": foundationNames, "posixEntriesUTF8Hex": nativeNames,
    "foundationPosixNamesAgree": foundationNames == nativeNames,
    "appleDoubleSidecars": names.filter { $0.hasPrefix("._") }.sorted(),
]
try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output)
