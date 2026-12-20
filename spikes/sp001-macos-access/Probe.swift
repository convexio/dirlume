// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation
import CoreServices
import Darwin

// Experimental code: all mutations are restricted to newly created probe fixtures.
let arguments = CommandLine.arguments
func argument(_ name: String) -> String {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
        fatalError("Missing argument " + name)
    }
    return arguments[index + 1]
}
let fixture = URL(fileURLWithPath: argument("--fixture"), isDirectory: true)
let output = URL(fileURLWithPath: argument("--output"))
let mode = argument("--mode")
let manager = FileManager.default
var observations: [[String: Any]] = []
var mutations: [[String: Any]] = []
var commandResults: [[String: Any]] = []

func sanitized(_ text: String) -> String {
    var result = text.replacingOccurrences(of: fixture.path, with: "<FIXTURE>")
    result = result.replacingOccurrences(of: NSHomeDirectory(), with: "<HOME>")
    result = result.replacingOccurrences(of: #"/Volumes/[^\n\r]+"#, with: "<VOLUME_PATH>", options: .regularExpression)
    result = result.replacingOccurrences(of: #"(?:smb|afp|sftp)://[^\s<]+"#, with: "<DESTINATION_URL>", options: .regularExpression)
    return result
}

func shape(_ value: Any) -> Any {
    if let dictionary = value as? [String: Any] {
        return dictionary.mapValues { shape($0) }
    }
    if let array = value as? [Any] { return array.map { shape($0) } }
    if value is String { return "string" }
    if value is Data { return "data" }
    if value is Date { return "date" }
    if value is NSNumber { return "numberOrBoolean" }
    return "other"
}

func sanitizedPropertyList(_ value: Any) -> Any {
    if let dictionary = value as? [String: Any] { return dictionary.mapValues { sanitizedPropertyList($0) } }
    if let array = value as? [Any] { return array.map { sanitizedPropertyList($0) } }
    if let string = value as? String { return sanitized(string) }
    return value
}

@MainActor func observe(_ label: String, _ relative: String) {
    let url = fixture.appendingPathComponent(relative)
    var information = stat()
    errno = 0
    let statResult = lstat(url.path, &information)
    let statError = errno
    errno = 0
    let accessResult = access(url.path, R_OK)
    let accessError = errno
    var byPath = DarwinBoolean(false)
    let excluded = CSBackupIsItemExcluded(url as CFURL, &byPath)
    var record: [String: Any] = [
        "phase": label, "entry": relative, "nativeExcluded": excluded,
        "nativeExcludeByPath": byPath.boolValue,
        "lstatResult": statResult, "lstatErrno": statError,
        "readAccessResult": accessResult, "readAccessErrno": accessError
    ]
    do {
        let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
        record["resourceExcluded"] = values.isExcludedFromBackup as Any? ?? NSNull()
    } catch {
        let error = error as NSError
        record["resourceError"] = ["domain": error.domain, "code": error.code]
    }
    errno = 0
    // Diagnostic only: this implementation-detail xattr is not a production API contract.
    let attributeSize = getxattr(url.path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, XATTR_NOFOLLOW)
    record["stickyAttributeSize"] = attributeSize
    record["stickyAttributeErrno"] = errno
    observations.append(record)
}

@MainActor func setExcluded(_ relative: String, _ excluded: Bool) {
    let url = fixture.appendingPathComponent(relative)
    let status = CSBackupSetItemExcluded(url as CFURL, excluded, false)
    mutations.append(["entry": relative, "excluded": excluded, "excludeByPath": false, "OSStatus": status])
}

@MainActor func command(_ name: String, _ args: [String], shapeOnly: Bool = false) {
    let stdout = fixture.appendingPathComponent("command-out")
    let stderr = fixture.appendingPathComponent("command-err")
    manager.createFile(atPath: stdout.path, contents: nil)
    manager.createFile(atPath: stderr.path, contents: nil)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
    process.arguments = args
    var record: [String: Any] = ["name": name, "arguments": args.map { sanitized($0) }]
    do {
        let outHandle = try FileHandle(forWritingTo: stdout)
        let errHandle = try FileHandle(forWritingTo: stderr)
        process.standardOutput = outHandle
        process.standardError = errHandle
        let start = Date()
        try process.run()
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.025) }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.1)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        try outHandle.close()
        try errHandle.close()
        let data = try Data(contentsOf: stdout)
        let errorData = try Data(contentsOf: stderr)
        record["terminationReason"] = process.terminationReason == .exit ? "exit" : "signal"
        record["terminationStatus"] = process.terminationStatus
        if process.terminationReason == .exit { record["exitCode"] = process.terminationStatus }
        record["timedOut"] = timedOut
        record["durationMilliseconds"] = Int(Date().timeIntervalSince(start) * 1000)
        if name == "latestbackup" || name == "listbackups" {
            let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            record["stdoutLineCount"] = lines.count
            record["stdoutTimestampOnlyLines"] = lines.allSatisfy {
                $0.range(of: #"^\d{4}-\d{2}-\d{2}-\d{6}$"#, options: .regularExpression) != nil
            }
        } else if name.hasPrefix("isexcluded"), let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            record["propertyList"] = sanitizedPropertyList(propertyList)
        } else if shapeOnly {
            // Destination identifiers, volume labels, URLs and mount paths are never retained.
            record["stdoutBytes"] = data.count
            if let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                record["propertyListShape"] = shape(propertyList)
            } else {
                record["propertyListParseable"] = false
            }
        } else {
            record["stdout"] = sanitized(String(decoding: data, as: UTF8.self))
        }
        record["stderr"] = sanitized(String(decoding: errorData, as: UTF8.self))
    } catch {
        let error = error as NSError
        record["launchError"] = ["domain": error.domain, "code": error.code]
    }
    try? manager.removeItem(at: stdout)
    try? manager.removeItem(at: stderr)
    commandResults.append(record)
}

guard !manager.fileExists(atPath: fixture.path) else { fatalError("Fixture must not already exist") }
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
try manager.createDirectory(at: fixture.appendingPathComponent("parent"), withIntermediateDirectories: false)
try manager.createDirectory(at: fixture.appendingPathComponent("denied"), withIntermediateDirectories: false)
for name in ["ordinary", "direct", "parent/child", "denied/child"] {
    try Data("fixture".utf8).write(to: fixture.appendingPathComponent(name))
}
defer {
    chmod(fixture.appendingPathComponent("denied").path, 0o700)
    try? manager.removeItem(at: fixture)
}
observe("baseline", "ordinary")
observe("baseline", "direct")
observe("baseline", "parent")
observe("baseline", "parent/child")
observe("nonexistent", "absent/child")
setExcluded("direct", true)
observe("direct-sticky", "direct")
command("isexcluded-direct", ["isexcluded", "-X", fixture.appendingPathComponent("direct").path])
setExcluded("parent", true)
observe("ancestor-sticky", "parent")
observe("ancestor-sticky", "parent/child")
command("isexcluded-inherited", ["isexcluded", "-X", fixture.appendingPathComponent("parent/child").path])
setExcluded("parent/child", false)
observe("child-inclusion-under-excluded-parent", "parent/child")
setExcluded("parent", false)
observe("ancestor-cleared", "parent/child")
try manager.moveItem(at: fixture.appendingPathComponent("direct"), to: fixture.appendingPathComponent("renamed"))
observe("sticky-after-rename", "renamed")
setExcluded("renamed", false)
observe("sticky-cleared", "renamed")
chmod(fixture.appendingPathComponent("denied").path, 0)
observe("denied-ancestor", "denied/child")
command("isexcluded-denied", ["isexcluded", "-X", fixture.appendingPathComponent("denied/child").path])
chmod(fixture.appendingPathComponent("denied").path, 0o700)
command("destinationinfo", ["destinationinfo", "-X"], shapeOnly: true)
command("latestbackup", ["latestbackup", "-t"])
command("listbackups", ["listbackups", "-t"])
let report: [String: Any] = [
    "schemaVersion": 1, "mode": mode, "euidIsRoot": geteuid() == 0,
    "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
    "bundleIdentifier": Bundle.main.bundleIdentifier ?? "none",
    "observations": observations, "mutations": mutations, "commands": commandResults,
    "unverified": ["Developer ID", "Full Disk Access state", "privacy revocation", "private containers", "isolated backup destination", "root helper", "fixed-path/volume mutations"]
]
let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
try data.write(to: output, options: .atomic)
