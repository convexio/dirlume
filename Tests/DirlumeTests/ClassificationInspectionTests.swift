// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import Darwin
import DirlumeCore
import Foundation
import Testing

@Test func wideCacheDirectoriesKeepBoundedEvidence() throws {
    let f = try Fixture()
    defer { f.clean() }
    let chrome = try f.directory("chrome")
    let cargo = try f.directory("cargo")
    for i in 0..<600 {
        try f.file("chrome/Cache_Data/payload-\(i)")
        try f.file("cargo/registry/part-\(i).crate")
    }
    try f.file("chrome/Cache_Data/index")
    let classifier = try Classifier(bindings: [
        .init(root: chrome, family: "chrome", provenance: "fixture", ruleID: "app.chrome.cache"),
        .init(root: cargo, family: "rust", provenance: "fixture", ruleID: "cargo.registry"),
    ])
    #expect(classifier.classify(try entry(chrome)).map(\.id) == ["app.chrome.cache"])
    let matches = classifier.classify(try entry(cargo))
    #expect(matches.map(\.id) == ["cargo.registry"])
    #expect(matches.first?.evidence.contains(where: { $0.contains("Inspection budget reached") }) == true)
    #expect(try Classifier().classify(entry(chrome)).isEmpty)
}

@Test func exactCacheSignatureDoesNotCrossSymlinkedAncestor() throws {
    let f = try Fixture()
    defer { f.clean() }
    let chrome = try f.directory("chrome")
    let payload = try f.directory("outside")
    try f.file("outside/index")
    let alias = chrome.appending("Cache_Data")
    #expect(payload.withCString { src in alias.withCString { symlink(src, $0) } } == 0)
    let classifier = try Classifier(bindings: [
        .init(root: chrome, family: "chrome", provenance: "fixture", ruleID: "app.chrome.cache")
    ])
    #expect(classifier.classify(try entry(chrome)).isEmpty)
}

@Test func incompleteNearestContextDoesNotBorrowOuterProject() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("project/package.json", "{}")
    for i in 0..<600 { try f.file("project/nested/filler-\(i)") }
    try f.file("project/nested/package.json", "malformed")
    try f.file("project/nested/node_modules/.package-lock.json", "{}")
    #expect(try Classifier().classify(entry(f.path("project/nested/node_modules"))).isEmpty)
}
