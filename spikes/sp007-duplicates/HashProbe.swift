// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation
import CryptoKit
import Darwin

// Experimental content format. This is not a production action implementation.
let args = CommandLine.arguments
guard args.count >= 2 else { exit(64) }
let path = args[1]
let mutation = args.count > 2 ? args[2] : ""
let started = DispatchTime.now().uptimeNanoseconds
let capacity = 64 * 1024
func token(_ s: stat) -> [Int64] {
    [Int64(s.st_dev), Int64(s.st_ino), Int64(s.st_mode), s.st_size,
     Int64(s.st_mtimespec.tv_sec), Int64(s.st_mtimespec.tv_nsec),
     Int64(s.st_ctimespec.tv_sec), Int64(s.st_ctimespec.tv_nsec), Int64(s.st_flags)]
}
func emit(_ report: [String: Any]) -> Never {
    let bytes = try! JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
    print(String(decoding: bytes, as: UTF8.self)); exit(0)
}
var initial = stat()
guard lstat(path, &initial) == 0 else { emit(["status": "rejected", "errno": errno]) }
guard initial.st_mode & S_IFMT == S_IFREG else { emit(["status": "rejected", "reason": "not regular file"]) }
guard initial.st_flags & UInt32(SF_DATALESS) == 0 else { emit(["status": "cloudSkipped", "bytesRead": 0]) }
let fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
guard fd >= 0 else { emit(["status": "rejected", "errno": errno]) }
defer { close(fd) }
var before = stat()
guard fstat(fd, &before) == 0, initial.st_dev == before.st_dev, initial.st_ino == before.st_ino
else { emit(["status": "rejected", "reason": "changed binding"]) }
let forkLength = fgetxattr(fd, "com.apple.ResourceFork", nil, 0, 0, 0)
let forkError = errno
guard forkLength >= 0 || forkError == ENOATTR else { emit(["status": "rejected", "errno": forkError]) }
let resourceLength = max(forkLength, 0)
guard resourceLength <= Int(UInt32.max), before.st_size >= 0 else {
    emit(["status": "unsupported", "reason": "resource fork offset limit"])
}
var digest = SHA256()
digest.update(data: Data("DIRLUME-CONTENT\0v1\0".utf8))
func frame(_ tag: UInt8, _ length: UInt64, _ hash: inout SHA256) {
    hash.update(data: Data([tag]))
    var bigEndian = length.bigEndian
    withUnsafeBytes(of: &bigEndian) { hash.update(data: Data($0)) }
}
frame(1, UInt64(before.st_size), &digest)
var buffer = [UInt8](repeating: 0, count: capacity)
var bytesRead = 0, dataRead = 0, resourceRead = 0, injected = false
while Int64(dataRead) < before.st_size {
    let wanted = min(capacity, Int(before.st_size-Int64(dataRead)))
    let count = read(fd, &buffer, wanted)
    if count < 0 && errno == EINTR { continue }
    guard count >= 0 else { emit(["status": "rejected", "errno": errno]) }
    guard count > 0 else { emit(["status":"rejected","reason":"early EOF"]) }
    digest.update(data: Data(buffer.prefix(count)))
    bytesRead += count; dataRead += count
    if !injected && !mutation.isEmpty {
        injected = true
        let writeFD = open(path, O_WRONLY | O_NOFOLLOW_ANY)
        if writeFD >= 0 {
            if mutation == "data" {
                var value: UInt8 = 0x7f
                _ = pwrite(writeFD, &value, 1, 0)
            } else if mutation == "resource" {
                let data = Data("changed-resource".utf8)
                _ = data.withUnsafeBytes { fsetxattr(writeFD, "com.apple.ResourceFork", $0.baseAddress, data.count, 0, 0) }
            } else if mutation == "grow" {
                var value: UInt8 = 0x7f
                _ = pwrite(writeFD, &value, 1, before.st_size)
            }
            close(writeFD)
        }
        if mutation == "cancel" {
            emit(["status":"cancelled","bytesRead":bytesRead,"maxBufferBytes":capacity,"digest":""])
        }
    }
}
var extraByte: UInt8 = 0
var eofRead = read(fd, &extraByte, 1)
while eofRead < 0 && errno == EINTR { eofRead=read(fd,&extraByte,1) }
guard eofRead == 0 else {
    emit(["status":"rejected","reason":"data grew beyond declared size","bytesRead":bytesRead+max(eofRead,0),
          "declaredDataBytes":before.st_size])
}
frame(2, UInt64(resourceLength), &digest)
while resourceRead < resourceLength {
    let wanted = min(capacity, resourceLength - resourceRead)
    let count = fgetxattr(fd, "com.apple.ResourceFork", &buffer, wanted, UInt32(resourceRead), 0)
    guard count > 0, count <= wanted else { emit(["status": "rejected", "reason": "resource read", "errno": errno]) }
    digest.update(data: Data(buffer.prefix(count)))
    resourceRead += count; bytesRead += count
}
var after = stat(), current = stat()
guard fstat(fd, &after) == 0, lstat(path, &current) == 0 else {
    emit(["status": "rejected", "reason": "post-read lookup"])
}
let afterFork = fgetxattr(fd, "com.apple.ResourceFork", nil, 0, 0, 0)
let forkValid = afterFork >= 0 || errno == ENOATTR
let stable = token(before) == token(after) && token(after) == token(current)
    && dataRead == before.st_size && resourceRead == resourceLength
    && forkValid && max(afterFork, 0) == resourceLength
emit([
    "schemaVersion": 1, "contentDefinition": "dirlume-forks-v1",
    "status": stable ? "complete" : "rejected", "stable": stable,
    "digest": stable ? digest.finalize().map { String(format: "%02x", $0) }.joined() : "",
    "dataBytes": dataRead, "resourceBytes": resourceRead, "bytesRead": bytesRead,
    "maxBufferBytes": capacity, "compressedFlag": before.st_flags & UInt32(UF_COMPRESSED) != 0,
    "durationMilliseconds": Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
])
