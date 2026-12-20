// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import CryptoKit
import DirlumeCore
import Foundation
import Testing

@Test func classificationRequiresNearestValidContext() throws {
    let f = try Fixture()
    defer { f.clean() }
    let c = try Classifier()
    try f.file("project/package.json", "{\"name\":\"fixture\"}")
    try f.file("project/node_modules/.package-lock.json", "{}")
    #expect(c.classify(try entry(f.path("project/node_modules"))).contains { $0.id == "js.dependencies" })
    try f.file("unrelated/node_modules/.package-lock.json", "{}")
    #expect(c.classify(try entry(f.path("unrelated/node_modules"))).isEmpty)
    try f.file("project/nested/package.json", "malformed")
    try f.file("project/nested/node_modules/.package-lock.json", "{}")
    #expect(c.classify(try entry(f.path("project/nested/node_modules"))).isEmpty)
    try f.file("project/.turbo/cache/key.tar.zst", "data")
    #expect(c.classify(try entry(f.path("project/.turbo"))).isEmpty)
}

@Test func allEcosystemsAndBoundApplicationRolesPresent() throws {
    let c = try Classifier()
    #expect(
        Set(c.rules.map(\.family)).isSuperset(of: [
            "javascript", "rust", "python", "swift", "xcode", "go", "gradle", "maven", "dotnet", "chrome", "chromium",
            "intellij",
        ]))
    let f = try Fixture()
    defer { f.clean() }
    try f.file("cache/Chrome/Default/Cache/Cache_Data/index")
    try f.file("cache/Chrome/Default/History", "unique history")
    let classifier = try Classifier(bindings: [
        CacheBinding(root: f.path("cache"), family: "chrome", provenance: "Explicit test binding")
    ])
    #expect(!classifier.classify(try entry(f.path("cache/Chrome/Default/Cache"))).isEmpty)
    #expect(classifier.classify(try entry(f.path("cache/Chrome/Default"))).isEmpty)
    #expect(c.classify(try entry(f.path("cache/Chrome/Default/Cache"))).isEmpty)
}

@Test func productionPredicatesRecognizeRealRolesAndRejectRenamedPayloads() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("python/pyproject.toml", "[project]\nname='fixture'\nversion='1'")
    try f.file("python/src/sample.py", "value=1")
    let pyc = try f.file("python/src/__pycache__/sample.cpython-312.pyc", "")
    try Data([0xcb, 0x0d, 0x0d, 0x0a] + Array(repeating: 0, count: 12)).write(to: pyc.url)
    let c = try Classifier()
    #expect(c.classify(try entry(f.path("python/src/__pycache__"))).contains { $0.id == "python.bytecode" })
    try Data("text renamed to pyc".utf8).write(to: pyc.url)
    #expect(c.classify(try entry(f.path("python/src/__pycache__"))).isEmpty)
    try f.file("gradle/build.gradle", "plugins { id 'java' }")
    let cls = try f.file("gradle/build/classes/java/main/org/example/Example.class", "")
    try Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 71]).write(to: cls.url)
    #expect(c.classify(try entry(f.path("gradle/build"))).contains { $0.id == "gradle.build" })
    try Data("not a class".utf8).write(to: cls.url)
    #expect(c.classify(try entry(f.path("gradle/build"))).isEmpty)
    let cache = try f.directory("custom-npm-cache")
    let payload = Data("local package bytes".utf8)
    let digest = Data(SHA512.hash(data: payload))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    let content =
        "custom-npm-cache/content-v2/sha512/" + hex.prefix(2) + "/" + hex.dropFirst(2).prefix(2) + "/"
        + hex.dropFirst(4)
    let stored = try f.file(content, "")
    try payload.write(to: stored.url)
    let record = try JSONSerialization.data(
        withJSONObject: [
            "key": "fixture-package", "size": payload.count, "integrity": "sha512-" + digest.base64EncodedString(),
        ], options: [.sortedKeys])
    let checksum = Insecure.SHA1.hash(data: record).map { String(format: "%02x", $0) }.joined()
    let index = try f.file(
        "custom-npm-cache/index-v5/aa/bb/entry", checksum + "\t" + String(decoding: record, as: UTF8.self) + "\n")
    let bound = try Classifier(bindings: [
        CacheBinding(
            root: cache, family: "javascript", provenance: "Controlled npm fixture", ruleID: "npm.download",
            producerVersion: "11.20.0")
    ])
    #expect(bound.classify(try entry(cache)).contains { $0.id == "npm.download" })
    try Data("wrong-checksum\t{}\n".utf8).write(to: index.url)
    #expect(bound.classify(try entry(cache)).isEmpty)
}
