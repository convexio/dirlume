// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CryptoKit
import DirlumeCore
import Foundation

extension Versions {
    /// Component versions with the bundled rule pack's `pack_version`.
    public static var current: Versions { Versions(rules: Classifier.bundledPackVersion) }
}

extension AnalysisKind {
    /// Classification rows are only reusable by a classifier with the same rule pack, explicit
    /// bindings and discovered locations. The app and CLI share this key, so either can read rows
    /// the other wrote under the same configuration.
    public static func classification(
        packVersion: String = Classifier.bundledPackVersion, bindings: [CacheBinding], locations: CacheLocations?
    ) -> String {
        // Binding identifiers are per-session UUIDs in the CLI; key on the evidence-relevant fields.
        let fields = bindings.map {
            [$0.root.bytes.base64EncodedString(), $0.family, $0.provenance, $0.ruleID ?? "", $0.producerVersion ?? ""]
        }
        let data = (try? Codec.encoder().encode(fields)) ?? Data()
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return "classification:" + packVersion + ":locations-v3:" + digest + ":"
            + (locations?.fingerprint ?? "no-discovery")
    }
}
