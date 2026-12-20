// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation
import Darwin
import CryptoKit

// Experimental fixture probe; never accepts arbitrary production roots.
let fm = FileManager.default
let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
let fixture = base.appendingPathComponent("fixture", isDirectory: true)
let benchmark = base.appendingPathComponent("benchmark", isDirectory: true)
let keys: Set<URLResourceKey> = [
    .fileSizeKey, .fileAllocatedSizeKey, .totalFileSizeKey, .totalFileAllocatedSizeKey,
    .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
    .fileResourceIdentifierKey, .generationIdentifierKey, .fileContentIdentifierKey,
    .mayShareFileContentKey, .isSparseKey, .isMountTriggerKey, .volumeUUIDStringKey,
    .volumeSupportsCaseSensitiveNamesKey, .contentModificationDateKey,
    .attributeModificationDateKey
]

func require(_ result: Int32, _ operation: String) throws {
    if result != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: operation]) }
}
func file(_ relative: String) -> URL { fixture.appendingPathComponent(relative) }
func relativePath(_ url: URL) -> String {
    for prefix in [fixture.path + "/", "/private" + fixture.path + "/"] {
        if url.path.hasPrefix(prefix) { return String(url.path.dropFirst(prefix.count)) }
    }
    return "<outside-fixture>"
}
@MainActor func put(_ path: URL, _ data: Data) throws {
    try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: path)
}
func digestDescription(_ value: Any?) -> Any {
    guard let value else { return NSNull() }
    let bytes = (value as? Data) ?? Data(String(describing: value).utf8)
    return SHA256.hash(data: bytes).prefix(12).map { String(format: "%02x", $0) }.joined()
}
func posix(_ url: URL) -> [String: Any] {
    var s = stat()
    let result = url.withUnsafeFileSystemRepresentation { lstat($0!, &s) }
    guard result == 0 else { return ["errno": errno] }
    return [
        "device": s.st_dev, "inode": s.st_ino, "generation": s.st_gen,
        "link_count": s.st_nlink, "mode": s.st_mode,
        "data_size": s.st_size, "allocated_512": s.st_blocks * 512,
        "mtime_seconds": s.st_mtimespec.tv_sec, "mtime_nanoseconds": s.st_mtimespec.tv_nsec,
        "ctime_seconds": s.st_ctimespec.tv_sec, "ctime_nanoseconds": s.st_ctimespec.tv_nsec,
        "birth_seconds": s.st_birthtimespec.tv_sec, "birth_nanoseconds": s.st_birthtimespec.tv_nsec,
        "flags": s.st_flags
    ]
}
func foundation(_ url: URL) -> [String: Any] {
    do {
        let r = try url.resourceValues(forKeys: keys)
        return [
            "file_size": r.fileSize as Any? ?? NSNull(),
            "file_allocated": r.fileAllocatedSize as Any? ?? NSNull(),
            "total_size": r.totalFileSize as Any? ?? NSNull(),
            "total_allocated": r.totalFileAllocatedSize as Any? ?? NSNull(),
            "is_regular": r.isRegularFile as Any? ?? NSNull(),
            "is_directory": r.isDirectory as Any? ?? NSNull(),
            "is_symlink": r.isSymbolicLink as Any? ?? NSNull(),
            "is_package": r.isPackage as Any? ?? NSNull(),
            "is_sparse": r.isSparse as Any? ?? NSNull(),
            "may_share": r.mayShareFileContent as Any? ?? NSNull(),
            "is_mount_trigger": r.isMountTrigger as Any? ?? NSNull(),
            "content_id": r.fileContentIdentifier as Any? ?? NSNull(),
            "resource_id_hash": digestDescription(r.fileResourceIdentifier),
            "resource_id_encoding": r.fileResourceIdentifier is Data ? "DataBytes" : "DescriptionFallback",
            "generation_id_hash": digestDescription(r.generationIdentifier),
            "volume_id_available": r.volumeUUIDString != nil,
            "volume_uuid_hash": digestDescription(r.volumeUUIDString),
            "case_sensitive": r.volumeSupportsCaseSensitiveNames as Any? ?? NSNull(),
            "mtime": r.contentModificationDate?.timeIntervalSince1970 as Any? ?? NSNull()
        ]
    } catch let error as NSError {
        return ["error_domain": error.domain, "error_code": error.code]
    }
}
func observe(_ url: URL) -> [String: Any] {
    ["posix": posix(url), "foundation": foundation(URL(fileURLWithPath: url.path)),
     "foundation_supplied_url": foundation(url)]
}
@MainActor func enumeration(_ root: URL, options: FileManager.DirectoryEnumerationOptions = []) -> [String: Any] {
    var errors: [[String: Any]] = []
    var paths: [String] = []
    let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: options) { url, error in
        let e = error as NSError
        errors.append(["path": relativePath(url), "domain": e.domain, "code": e.code])
        return true
    }!
    while let url = enumerator.nextObject() as? URL {
        paths.append(relativePath(url))
    }
    return ["paths": paths.sorted(), "errors": errors]
}
func clockSeconds() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
@MainActor func foundationBenchmark() -> [String: Any] {
    let benchmarkKeys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .fileAllocatedSizeKey]
    let start = clockSeconds()
    var entries = 0, files = 0, logical = 0, allocated = 0, errors = 0
    let iterator = fm.enumerator(at: benchmark, includingPropertiesForKeys: benchmarkKeys, options: []) { _, _ in errors += 1; return true }!
    while let url = iterator.nextObject() as? URL {
        entries += 1
        do {
            let r = try url.resourceValues(forKeys: Set(benchmarkKeys))
            if r.isRegularFile == true { files += 1; logical += r.fileSize ?? 0; allocated += r.fileAllocatedSize ?? 0 }
        } catch { errors += 1 }
    }
    return ["entries": entries, "files": files, "logical_data_fork": logical, "allocated_data_fork": allocated, "errors": errors, "seconds": clockSeconds() - start]
}
func posixBenchmark() -> [String: Any] {
    let start = clockSeconds()
    var paths = [benchmark.path], entries = 0, files = 0, logical: Int64 = 0, allocated: Int64 = 0, errors = 0
    while let path = paths.popLast() {
        guard let directory = opendir(path) else { errors += 1; continue }
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            let child = path + "/" + name
            var s = stat()
            if lstat(child, &s) != 0 { errors += 1; continue }
            entries += 1
            if s.st_mode & S_IFMT == S_IFDIR { paths.append(child) }
            else if s.st_mode & S_IFMT == S_IFREG { files += 1; logical += s.st_size; allocated += s.st_blocks * 512 }
        }
        closedir(directory)
    }
    return ["entries": entries, "files": files, "logical_data_fork": logical, "allocated_data_fork": allocated, "errors": errors, "seconds": clockSeconds() - start]
}

if CommandLine.arguments.count > 3 && CommandLine.arguments[2] == "--observe" {
    let data = try JSONSerialization.data(withJSONObject: observe(base.appendingPathComponent(CommandLine.arguments[3])), options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    exit(0)
}
if CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "--benchmark" {
    let encoder = JSONSerialization.WritingOptions.sortedKeys
    let data = try JSONSerialization.data(withJSONObject: ["foundation": foundationBenchmark(), "posix": posixBenchmark()], options: encoder)
    print(String(decoding: data, as: UTF8.self))
    exit(0)
}

try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
defer { _ = chmod(file("denied").path, 0o700) }
var result: [String: Any] = [:]
var fs = statfs()
try require(statfs(base.path, &fs), "statfs fixture volume")
let filesystem = withUnsafePointer(to: &fs.f_fstypename) { $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) } }
result["environment"] = ["os": ProcessInfo.processInfo.operatingSystemVersionString, "architecture": "arm64", "filesystem": filesystem, "euid_is_root": geteuid() == 0]

try put(file("root-a/regular.bin"), Data((0..<(1024 * 1024)).map { UInt8(truncatingIfNeeded: $0 * 31 + $0 / 97) }))
try put(file("root-a/empty"), Data())
try fm.createDirectory(at: file("root-b"), withIntermediateDirectories: true)
try require(link(file("root-a/regular.bin").path, file("root-b/hardlink.bin").path), "create hard link")
let cloneResult = clonefile(file("root-a/regular.bin").path, file("root-a/clone.bin").path, 0)
result["clone_creation"] = ["result": cloneResult, "errno": cloneResult == 0 ? 0 : errno]
let sparseFD = open(file("root-a/sparse.bin").path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
guard sparseFD >= 0 else { fatalError("sparse fixture creation failed") }
try require(ftruncate(sparseFD, 16 * 1024 * 1024), "truncate sparse fixture")
var byte: UInt8 = 42
_ = pwrite(sparseFD, &byte, 1, 0)
_ = pwrite(sparseFD, &byte, 1, 16 * 1024 * 1024 - 1)
result["sparse_before_punch"] = posix(file("root-a/sparse.bin"))
var hole = fpunchhole_t(fp_flags: 0, reserved: 0, fp_offset: 4096, fp_length: 16 * 1024 * 1024 - 8192)
let punchResult = fcntl(sparseFD, F_PUNCHHOLE, &hole)
result["sparse_punch"] = ["result": punchResult, "errno": punchResult == 0 ? 0 : errno]
_ = close(sparseFD)
try put(file("root-a/resource-fork.bin"), Data("abc".utf8))
let resourcePath = file("root-a/resource-fork.bin").path + "/..namedfork/rsrc"
let resourceFD = open(resourcePath, O_WRONLY | O_CREAT, 0o600)
if resourceFD >= 0 {
    let data = Data(repeating: 0x52, count: 8192)
    _ = data.withUnsafeBytes { write(resourceFD, $0.baseAddress, data.count) }
    _ = close(resourceFD)
    result["resource_fork_creation"] = ["result": 0]
} else { result["resource_fork_creation"] = ["result": -1, "errno": errno] }
try put(file("Example.app/Contents/Info.plist"), Data("""
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleIdentifier</key><string>test.dirlume.sp002</string></dict></plist>
""".utf8))
try put(file("root-a/hidden/.hidden"), Data([1, 2]))
try put(file("root-a/CaseName"), Data("case".utf8))
let caseCreation = open(file("root-a/casename").path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
result["case_distinct_creation"] = ["result": caseCreation < 0 ? -1 : 0, "errno": caseCreation < 0 ? errno : 0]
if caseCreation >= 0 { _ = close(caseCreation) }
try put(file("root-a/caf\u{00e9}"), Data("unicode".utf8))
let decomposed = file("root-a/cafe\u{0301}").path
let unicodeCreation = open(decomposed, O_CREAT | O_EXCL | O_WRONLY, 0o600)
result["unicode_distinct_creation"] = ["result": unicodeCreation < 0 ? -1 : 0, "errno": unicodeCreation < 0 ? errno : 0]
if unicodeCreation >= 0 { _ = close(unicodeCreation) }
try fm.createSymbolicLink(atPath: file("root-a/link-to-root-b").path, withDestinationPath: "../root-b")
try fm.createSymbolicLink(atPath: file("root-a/self-cycle").path, withDestinationPath: ".")
try fm.createSymbolicLink(atPath: file("root-a/link-to-regular").path, withDestinationPath: "regular.bin")
try fm.createSymbolicLink(atPath: file("root-a/dangling-link").path, withDestinationPath: "does-not-exist")
try put(file("denied/secret"), Data("denied fixture".utf8))
_ = chmod(file("denied").path, 0)

var observations: [String: Any] = [:]
for relative in ["root-a/regular.bin", "root-b/hardlink.bin", "root-a/clone.bin", "root-a/empty", "root-a/sparse.bin", "root-a/resource-fork.bin", "Example.app", "root-a/link-to-regular", "root-a/link-to-root-b", "root-a/dangling-link", "denied/secret"] {
    observations[relative] = observe(file(relative))
}
result["metadata"] = observations
result["foundation_enumeration"] = enumeration(fixture)
result["foundation_skip_packages"] = enumeration(fixture, options: [.skipsPackageDescendants])
if cloneResult == 0 {
    let cloneBefore = observe(file("root-a/clone.bin"))
    let cloneHandle = try FileHandle(forWritingTo: file("root-a/clone.bin"))
    try cloneHandle.write(contentsOf: Data([0xff]))
    try cloneHandle.close()
    result["clone_divergence"] = [
        "before": cloneBefore, "after": observe(file("root-a/clone.bin")),
        "original_after": observe(file("root-a/regular.bin"))
    ]
}

// Explicitly compare cached URL values with a new URL and cleared cache.
var cachedURL = file("cache-test.bin")
try put(cachedURL, Data([1, 2, 3]))
let cacheBefore = foundation(cachedURL)
let handle = try FileHandle(forWritingTo: cachedURL)
try handle.seekToEnd()
try handle.write(contentsOf: Data(repeating: 7, count: 97))
try handle.close()
let cacheAfter = foundation(cachedURL)
let freshAfter = foundation(URL(fileURLWithPath: cachedURL.path))
cachedURL.removeAllCachedResourceValues()
let clearedAfter = foundation(cachedURL)
result["url_cache_mutation"] = ["before": cacheBefore, "same_url_after": cacheAfter, "fresh_url_after": freshAfter, "cleared_url_after": clearedAfter, "posix_after": posix(cachedURL)]

let identityURL = file("identity-original.bin")
try put(identityURL, Data("same".utf8))
let identityBefore = observe(identityURL)
let renamedURL = file("identity-renamed.bin")
try fm.moveItem(at: identityURL, to: renamedURL)
let identityRenamed = observe(renamedURL)
let retainedCachedAfterRename = foundation(identityURL)
let writeHandle = try FileHandle(forWritingTo: renamedURL)
try writeHandle.write(contentsOf: Data("diff".utf8))
try writeHandle.close()
let identityMutated = observe(renamedURL)
// Restoring mtime demonstrates why size+mtime alone is insufficient.
if let p = identityRenamed["posix"] as? [String: Any],
   let sec = p["mtime_seconds"] as? Int, let nsec = p["mtime_nanoseconds"] as? Int {
    var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), timespec(tv_sec: sec, tv_nsec: nsec)]
    _ = utimensat(AT_FDCWD, renamedURL.path, &times, 0)
}
let identityRestoredMtime = observe(renamedURL)
try Data("new!".utf8).write(to: renamedURL, options: .atomic)
let identityReplaced = observe(renamedURL)
result["identity_sequence"] = ["original": identityBefore, "renamed": identityRenamed, "old_url_after_rename": retainedCachedAfterRename, "old_path_fresh": observe(URL(fileURLWithPath: identityURL.path)), "same_size_mutation": identityMutated, "mtime_restored": identityRestoredMtime, "atomic_replacement": identityReplaced]

// Overlapping root enumeration records paths and identity attribution separately.
_ = chmod(file("denied").path, 0o700)
var allEntries: [(String, String, Int64, Int64)] = []
for rootRelative in ["root-a", "root-b", "root-a/hidden"] {
    let root = file(rootRelative)
    let iterator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [])!
    while let url = iterator.nextObject() as? URL {
        var s = stat()
        if lstat(url.path, &s) == 0 && s.st_mode & S_IFMT == S_IFREG {
            allEntries.append((relativePath(url), "\(s.st_dev):\(s.st_ino)", s.st_size, s.st_blocks * 512))
        }
    }
}
let paths = Dictionary(allEntries.map { ($0.0, $0) }, uniquingKeysWith: { first, _ in first })
let objects = Dictionary(paths.values.map { ($0.1, $0) }, uniquingKeysWith: { first, _ in first })
result["root_overlap_accounting"] = [
    "selected_roots": ["root-a", "root-b", "root-a/hidden"],
    "naive_regular_entries": allEntries.count, "unique_path_entries": paths.count, "unique_objects": objects.count,
    "naive_data_bytes": allEntries.reduce(0) { $0 + $1.2 },
    "unique_path_data_bytes": paths.values.reduce(0) { $0 + $1.2 },
    "unique_object_data_bytes": objects.values.reduce(0) { $0 + $1.2 },
    "unique_object_reported_allocated": objects.values.reduce(0) { $0 + $1.3 }
]

try fm.createDirectory(at: benchmark, withIntermediateDirectories: true)
for directory in 0..<100 {
    for item in 0..<200 {
        try put(benchmark.appendingPathComponent("d\(directory)/f\(item).bin"), Data(repeating: UInt8(truncatingIfNeeded: item), count: 128))
    }
}
result["benchmark_manifest"] = ["directories": 100, "regular_files": 20000, "bytes_per_file": 128, "cache_state": "warm after fixture generation"]
let output = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: output, as: UTF8.self))
