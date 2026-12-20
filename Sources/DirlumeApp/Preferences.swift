// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import CryptoKit
import DirlumeCore
import Foundation

struct Preferences: Codable, Sendable {
    var schemaVersion = 1
    var bindings: [CacheBinding] = []
    var protectedRoots: [FilePath] = []
    var scanWorkers = 0
    var scanRetention = 1
    var startupRoots: [FilePath] = []
    var rescanOnLaunch = true
    /// Explicit choice for showing Time Machine auditing; `nil` follows whether any protected folders exist.
    var backupAuditing: Bool?
    enum CodingKeys: String, CodingKey {
        case schemaVersion, bindings, protectedRoots, scanWorkers, scanRetention
        case startupRoots, rescanOnLaunch, backupAuditing
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard schemaVersion == 1 else { throw DirlumeError.message("Configuration is from a newer Dirlume version") }
        bindings = try c.decodeIfPresent([CacheBinding].self, forKey: .bindings) ?? []
        protectedRoots = try c.decodeIfPresent([FilePath].self, forKey: .protectedRoots) ?? []
        scanWorkers = max(0, min(32, try c.decodeIfPresent(Int.self, forKey: .scanWorkers) ?? 0))
        startupRoots = try c.decodeIfPresent([FilePath].self, forKey: .startupRoots) ?? []
        rescanOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .rescanOnLaunch) ?? true
        backupAuditing = try c.decodeIfPresent(Bool.self, forKey: .backupAuditing)
        // Honor existing retention choices; new installations keep one completed scan.
        scanRetention = max(0, min(1000, try c.decodeIfPresent(Int.self, forKey: .scanRetention) ?? 0))
    }
}
extension Preferences {
    /// Time Machine auditing UI is shown when turned on, or by default once any protected folders exist.
    var showsBackupAuditing: Bool {
        get { backupAuditing ?? !protectedRoots.isEmpty }
        set { backupAuditing = newValue }
    }
    private func digest<T: Encodable>(_ value: T) -> String {
        let data = (try? Codec.encoder().encode(value)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    var classificationKind: String {
        AnalysisKind.classification(bindings: bindings, locations: .current)
    }
    var recommendationKind: String { "recommendations:spotlight-v1:" + classificationKind + ":" + digest(protectedRoots) }
}
