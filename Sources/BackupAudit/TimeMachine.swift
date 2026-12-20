// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CoreServices
import Darwin
import DirlumeCore
import Foundation

/// Outcome of the latest-backup query. Raw values are the JSON wire format.
public enum TimeMachineHistoryState: String, Codable, Sendable {
    case available, noHistory, permissionLimited, timeout, cancelled, unavailable
}
public struct TimeMachineStatus: Codable, Sendable {
    public var destinations: [String]
    public var history: String
    public var historyState: TimeMachineHistoryState
    public var collected = Date()
}
public enum TimeMachineAudit {
    public static func policy(_ path: FilePath) -> PolicyEvidence {
        do {
            let token = try Metadata.token(path)
            let parent = try Metadata.openDirectory(path.parent)
            close(parent)
            guard path.withCString({ access($0, R_OK) }) == 0 else { throw Metadata.posix("Access preflight") }
            if token.kind == .directory {
                let fd = try Metadata.openDirectory(path)
                close(fd)
            }
            var byPath = DarwinBoolean(false)
            let excluded = CSBackupIsItemExcluded(path.url as CFURL, &byPath)
            guard try Metadata.token(path) == token else {
                throw DirlumeError.message("Item changed during exclusion query")
            }
            var reason =
                excluded
                ? "Effectively excluded; local item ownership of the exclusion is unresolved"
                : "Eligible under current Time Machine policy; this does not establish snapshot presence"
            if excluded {
                var p = path.parent
                for _ in 0..<128 {
                    if (try? Metadata.token(p)) == nil { break }
                    var ancestorByPath = DarwinBoolean(false)
                    if CSBackupIsItemExcluded(p.url as CFURL, &ancestorByPath) {
                        reason =
                            "Effectively excluded; ancestor \(p.display) is also excluded. Origin may be inherited or system-defined"
                        break
                    }
                    if p == p.parent { break }
                    p = p.parent
                }
            }
            if byPath.boolValue { reason += "; path-based exclusion reported" }
            return PolicyEvidence(excluded ? .excluded : .eligible, reason, adapter: "TimeMachine-native-v1")
        } catch { return PolicyEvidence(.unknown, error.localizedDescription, adapter: "TimeMachine-native-v1") }
    }
    public static func status(cancellation: Cancellation = Cancellation()) throws -> TimeMachineStatus {
        let r = try ProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/tmutil"), arguments: ["destinationinfo", "-X"], timeout: 5,
            cancellation: cancellation)
        var destinations: [String] = []
        if r.complete,
            let plist = try? PropertyListSerialization.propertyList(from: r.stdout, format: nil) as? [String: Any],
            let values = plist["Destinations"] as? [[String: Any]]
        {
            destinations = values.map {
                "\($0["Name"] as? String ?? "Destination") · \($0["Kind"] as? String ?? "unknown type")"
            }
        } else {
            destinations = [
                r.timedOut ? "Destination query timed out" : "Destination information unavailable or access limited"
            ]
        }
        let h = try ProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/tmutil"), arguments: ["latestbackup", "-t"], timeout: 5,
            cancellation: cancellation)
        let raw = String(decoding: h.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let diagnostic = String(decoding: h.stderr, as: UTF8.self).lowercased()
        let denied = ["full disk access", "operation not permitted", "permission denied", "must be run as root"]
            .contains { diagnostic.contains($0) }
        let noHistory = diagnostic.contains("no backups found") || diagnostic.contains("no backups were found")
        let state: TimeMachineHistoryState =
            h.timedOut
            ? .timeout
            : h.cancelled
                ? .cancelled
                : denied
                    ? .permissionLimited
                    : noHistory ? .noHistory : h.complete ? (raw.isEmpty ? .noHistory : .available) : .unavailable
        return TimeMachineStatus(
            destinations: destinations,
            history: h.complete ? raw : "Last completed backup unavailable; review Time Machine access and destination",
            historyState: state)
    }
    public static func applyItemExclusion(_ excluded: Bool, path: FilePath, expected: ChangeToken, before: PolicyState)
        throws -> PolicyEvidence
    {
        guard try Metadata.token(path) == expected, policy(path).state == before else {
            throw DirlumeError.message("Item or policy changed since review")
        }
        let result = CSBackupSetItemExcluded(path.url as CFURL, excluded, false)
        guard result == noErr else {
            throw DirlumeError.message("Time Machine item change refused (OSStatus \(result))")
        }
        var after = policy(path)
        after.reason = "Item change accepted. " + after.reason
        return after
    }
}
