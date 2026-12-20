// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import Foundation
import Testing

@testable import Classification

private func bundledPackJSON() throws -> [String: Any] {
    let url = try #require(Classifier.bundledURL)
    return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
}
private func mutatingRule(_ id: String, _ change: (inout [String: Any]) -> Void) throws -> Data {
    var pack = try bundledPackJSON()
    var rules = try #require(pack["rules"] as? [[String: Any]])
    let index = try #require(rules.firstIndex { $0["id"] as? String == id })
    change(&rules[index])
    pack["rules"] = rules
    return try JSONSerialization.data(withJSONObject: pack)
}

@Test func bundledRulePackLoadsAndNamesOnlyKnownValidators() throws {
    let pack = try RulePack.load(JSONSerialization.data(withJSONObject: bundledPackJSON()))
    #expect(pack.schemaVersion == RulePack.schema)
    #expect(pack.packVersion == Classifier.bundledPackVersion)
    // Every tool-managed rule names a validator; the referenced validators are all implemented.
    #expect(pack.rules.filter { $0.category == .toolManagedCache }.allSatisfy { $0.validator != nil })
    let used = Set(pack.rules.compactMap(\.validator))
    #expect(used == Set(RuleValidator.allCases))
    #expect(Set(pack.rules.compactMap(\.structureValidator)) == Set(StructureValidator.allCases))
}

@Test func rulePackRejectsUnknownValidatorsAndInconsistentRules() throws {
    for (id, change) in [
        ("npm.download", { (rule: inout [String: Any]) in rule["validator"] = "run_npm_verify" }),
        ("gradle.downloads", { (rule: inout [String: Any]) in rule["structure_validator"] = "unknown" }),
        ("uv.cache", { (rule: inout [String: Any]) in rule.removeValue(forKey: "validator") }),
        ("cargo.registry", { (rule: inout [String: Any]) in rule["requires_dependency"] = "serde" }),
        ("js.next", { (rule: inout [String: Any]) in rule["context_markers"] = ["Cargo.toml"] }),
        ("uv.cache", { (rule: inout [String: Any]) in rule["maintenance_command"] = "uv cache prune" }),
        ("pip.download", { (rule: inout [String: Any]) in rule["locators"] = [["fallback": "/abs", "provenance": "x"]] }),
        ("js.turbo", { (rule: inout [String: Any]) in rule["category"] = "deletable" }),
    ] {
        let data = try mutatingRule(id, change)
        #expect(throws: DirlumeError.self, "\(id)") { try RulePack.load(data) }
    }
}
