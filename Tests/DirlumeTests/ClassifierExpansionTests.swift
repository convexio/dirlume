// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Recommendations
import Testing

@testable import Classification
@testable import DirlumeApp

private func bytecodeHeader(_ magic: UInt16, flags: UInt32 = 0) -> Data {
    Data(
        [
            UInt8(magic & 255), UInt8(magic >> 8), 13, 10, UInt8(flags & 255), UInt8((flags >> 8) & 255),
            UInt8((flags >> 16) & 255), UInt8(flags >> 24),
        ] + Array(repeating: 0, count: 8))
}

@Test func cacheTagFilenameAloneCannotEstablishPythonCacheStructure() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("project/pyproject.toml", "[project]\nname='fixture'\nversion='1'")
    let tag = try f.file("project/.ruff_cache/CACHEDIR.TAG", "unrelated file")
    let classifier = try Classifier(locations: nil)
    #expect(classifier.classify(try entry(tag.parent)).isEmpty)
    try Data("Signature: 8a477f597d28d172789f06886806bc55".utf8).write(to: tag.url)
    #expect(classifier.classify(try entry(tag.parent)).map(\.id) == ["python.ruff"])
    try FileManager.default.removeItem(at: tag.url)
    let external = try f.file("outside/tag", "Signature: 8a477f597d28d172789f06886806bc55")
    #expect(external.withCString { src in tag.withCString { symlink(src, $0) } } == 0)
    #expect(classifier.classify(try entry(tag.parent)).isEmpty)
}

@Test func pythonReleaseHeadersAndExactCacheTagsAreBounded() {
    for (tag, magic) in CPythonBytecode.magicNumbers {
        for optimization in ["", ".opt-1", ".opt-2"] {
            for flags: UInt32 in [0, 1, 2, 3] {
                let name = "sample.with.dots.cpython-\(tag)\(optimization).pyc"
                let header = bytecodeHeader(magic, flags: flags)
                #expect(CPythonBytecode.sourceName(cacheName: name, header: header) == "sample.with.dots.py")
                let offset = Data([99, 99, 99]) + header
                #expect(
                    CPythonBytecode.sourceName(cacheName: name, header: offset.dropFirst(3)) == "sample.with.dots.py")
            }
        }
        for flags: UInt32 in [4, 256, 65536, 0x0100_0000, UInt32.max] {
            #expect(
                CPythonBytecode.sourceName(
                    cacheName: "sample.cpython-\(tag).pyc", header: bytecodeHeader(magic, flags: flags)) == nil)
        }
        for name in [
            "sample.cpython-\(tag)9.pyc", "sample.cpython-\(tag).opt-9.pyc", "sample.cpython-\(tag)-pytest-9.pyc",
            ".cpython-\(tag).pyc",
        ] {
            #expect(CPythonBytecode.sourceName(cacheName: name, header: bytecodeHeader(magic)) == nil)
        }
    }
    #expect(CPythonBytecode.sourceName(cacheName: "sample.cpython-313.pyc", header: bytecodeHeader(3531)) == nil)
    #expect(CPythonBytecode.sourceName(cacheName: "sample.cpython-316.pyc", header: bytecodeHeader(3700)) == nil)
    #expect(
        CPythonBytecode.sourceName(cacheName: "sample.cpython-314.pyc", header: Data(repeating: 0, count: 15)) == nil)
}

@Test func modernBytecodeStillNeedsAdjacentSourceAndNearestPythonContext() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("project/pyproject.toml", "[project]\nname='fixture'\nversion='1'")
    let classifier = try Classifier(locations: nil)
    for (tag, magic) in CPythonBytecode.magicNumbers {
        let folder = "project/src/\(tag)"
        try f.file(folder + "/sample.with.dots.py", "value=1")
        let pyc = try f.file(folder + "/__pycache__/sample.with.dots.cpython-\(tag).opt-1.pyc", "")
        try bytecodeHeader(magic, flags: 3).write(to: pyc.url)
        let cache = pyc.parent
        #expect(classifier.classify(try entry(cache)).map(\.id) == ["python.bytecode"])
        try FileManager.default.removeItem(at: f.path(folder + "/sample.with.dots.py").url)
        #expect(classifier.classify(try entry(cache)).isEmpty)
    }
    try f.file("unrelated/sample.py", "value=1")
    let unbound = try f.file("unrelated/__pycache__/sample.cpython-314.pyc", "")
    try bytecodeHeader(3627).write(to: unbound.url)
    #expect(classifier.classify(try entry(unbound.parent)).isEmpty)
    try f.file("project/nested/package.json", "{}")
    try f.file("project/nested/sample.py", "value=1")
    let nested = try f.file("project/nested/__pycache__/sample.cpython-314.pyc", "")
    try bytecodeHeader(3627).write(to: nested.url)
    #expect(classifier.classify(try entry(nested.parent)).isEmpty)
}

@Test func downloadedArtifactLocationsExcludeOwnerHomesAndRetainedState() throws {
    let f = try Fixture()
    defer { f.clean() }
    let userHome = try f.directory("home")
    let locations = CacheLocations(userHome: userHome)
    let jar = try f.file("home/.gradle/caches/modules-2/files-2.1/org.example/lib/1.0/hash/lib.jar", "")
    try Data([0x50, 0x4b, 3, 4]).write(to: jar.url)
    try f.file("home/.gradle/init.d/retained.gradle", "retained configuration")
    let module = try f.file("home/go/pkg/mod/cache/download/example.com/lib/@v/v1.0.mod", "module example.com/lib\n")
    let pom = try f.file(
        "home/.m2/repository/org/example/lib/1.0/lib.pom",
        "<?xml version='1.0'?>\n<!-- license -->\n<project xmlns='urn:fixture'><modelVersion>4.0.0</modelVersion></project>"
    )
    let classifier = try Classifier(locations: locations)
    let gradle = f.path("home/.gradle/caches/modules-2/files-2.1")
    let go = f.path("home/go/pkg/mod/cache/download")
    #expect(classifier.classify(try entry(gradle)).map(\.id) == ["gradle.downloads"])
    #expect(classifier.classify(try entry(go)).map(\.id) == ["go.modules"])
    for path in [
        userHome, f.path("home/.gradle"), f.path("home/.gradle/caches"), f.path("home/.gradle/init.d"),
        f.path("home/go/pkg/mod"), f.path("home/.m2"),
    ] {
        #expect(classifier.classify(try entry(path)).isEmpty)
    }
    let repository = try entry(f.path("home/.m2/repository"))
    let maven = classifier.classify(repository)
    #expect(maven.map(\.category) == [.applicationState])
    #expect(!maven.contains { $0.isCleanupCandidate })
    #expect(RecommendationEngine.findings(entry: repository, classifications: maven).isEmpty)
    try Data("renamed jar".utf8).write(to: jar.url)
    try Data("// module not-a-declaration".utf8).write(to: module.url)
    try Data("<projectile></project>".utf8).write(to: pom.url)
    #expect(classifier.classify(try entry(gradle)).isEmpty)
    #expect(classifier.classify(try entry(go)).isEmpty)
    #expect(classifier.classify(repository).isEmpty)
    let custom = CacheLocations(
        userHome: userHome, environment: ["GOPATH": "/first:/second", "GRADLE_USER_HOME": "/custom-gradle"])
    #expect(
        custom.bindings.first(where: { $0.ruleID == "go.modules" })?.root == FilePath("/first/pkg/mod/cache/download"))
    #expect(
        custom.bindings.first(where: { $0.ruleID == "gradle.downloads" })?.root
            == FilePath("/custom-gradle/caches/modules-2/files-2.1"))
    let overridden = CacheLocations(
        userHome: userHome, environment: ["GOMODCACHE": "/custom-go", "GOPATH": "/ignored"])
    #expect(
        overridden.bindings.first(where: { $0.ruleID == "go.modules" })?.root == FilePath("/custom-go/cache/download"))
}

@Test func standardBrowserProfileRecognitionNeverEntersProfileState() throws {
    let f = try Fixture()
    defer { f.clean() }
    let userHome = try f.directory("home")
    let locations = CacheLocations(userHome: userHome)
    let classifier = try Classifier(locations: locations)
    let fingerprint = locations.fingerprint
    for (owner, profile, rule) in [
        ("Google/Chrome", "Profile 2", "app.chrome.cache"), ("Google/Chrome", "System Profile", "app.chrome.cache"),
        ("Chromium", "Default", "app.chromium.cache"), ("Chromium", "Profile 3", "app.chromium.cache"),
    ] {
        let prefix = "home/Library/Caches/\(owner)/\(profile)"
        try f.file(prefix + "/History", "retained history")
        try f.file(prefix + "/Cache/Cache_Data/index")
        let cache = f.path(prefix + "/Cache")
        #expect(classifier.classify(try entry(cache)).map(\.id) == [rule])
        #expect(classifier.classify(try entry(cache.parent)).isEmpty)
        #expect(try Classifier(locations: nil).classify(entry(cache)).isEmpty)
    }
    try f.file("home/Library/Caches/Google/Chrome/custom/Cache/Cache_Data/index")
    #expect(classifier.classify(try entry(f.path("home/Library/Caches/Google/Chrome/custom/Cache"))).isEmpty)
    let outside = try f.directory("outside/Profile 4/Cache/Cache_Data")
    try f.file("outside/Profile 4/Cache/Cache_Data/index")
    let alias = f.path("home/Library/Caches/Google/Chrome/Profile 4")
    #expect(outside.parent.parent.withCString { src in alias.withCString { symlink(src, $0) } } == 0)
    #expect(classifier.classify(try entry(alias.appending("Cache"))).isEmpty)
    #expect(locations.fingerprint == fingerprint)
}

@MainActor @Test func mavenRepositoryIsInspectableStateWithoutCleanupFindings() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let workspace = try f.directory("workspace")
    let repository = try f.directory("workspace/repository")
    try f.file("workspace/repository/org/example/local/1/local.pom", "<project><modelVersion>4.0.0</modelVersion></project>")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.preferences.bindings = [
        .init(root: repository, family: "maven", provenance: "Owned mixed local repository", ruleID: "maven.repository")
    ]
    // The single scanned folder opens directly, so the repository is listed as a row of its parent.
    let session = try FilesystemScanner(store: model.store).scan(roots: [workspace])
    model.session = session
    await model.browser.load()
    let observed = try #require(model.browser.entries.first { $0.path == repository })
    model.browser.selected = [observed.id]
    model.suggestions.classifyAll()
    try await waitForWork(model)
    #expect(model.suggestions.findings.isEmpty)
    await model.inspectSelection()
    await model.settle()
    #expect(model.inspector.classifications.map(\.category) == [.applicationState])
    #expect(model.inspector.classifications.first?.friendlyTitle == "Maven local artifact repository")
}
