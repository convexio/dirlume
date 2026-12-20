// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import Darwin
import DirlumeCore
import FilesystemIndex
import Foundation
import Recommendations
import Reporting
import Testing

@testable import Classification
@testable import DirlumeApp

@discardableResult func managedUV(_ f: Fixture, _ prefix: String) throws -> FilePath {
    try f.file(prefix + "/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
    try f.file(prefix + "/.lock", "")
    _ = try f.directory(prefix + "/wheels-v7/pypi")
    _ = try f.directory(prefix + "/archive-v0")
    try f.file(prefix + "/archive-v0/retained-package", "owned payload")
    return f.path(prefix)
}

@discardableResult func managedPlaywright(_ f: Fixture, _ prefix: String) throws -> FilePath {
    _ = try f.directory(prefix + "/.links")
    try f.file(prefix + "/chromium-1234/INSTALLATION_COMPLETE", "")
    let binary = try f.file(
        prefix
            + "/chromium-1234/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing",
        "")
    var header = Data(repeating: 0, count: 32)
    header.replaceSubrange(0..<8, with: [0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1])
    header[12] = 2
    try header.write(to: binary.url)
    #expect(binary.withCString { chmod($0, 0o700) } == 0)
    return f.path(prefix)
}

@Test func uvRecognitionRequiresSupportedSharedCacheLayout() throws {
    let f = try Fixture()
    defer { f.clean() }
    let userHome = try f.directory("home")
    let classifier = try Classifier(locations: CacheLocations(userHome: userHome))
    let root = try managedUV(f, "home/.cache/uv")
    let observed = try entry(root)
    let classes = classifier.inspect(observed)
    #expect(classes.classifications.map(\.id) == ["uv.cache"])
    #expect(classes.diagnostics.isEmpty)
    #expect(classes.classifications.allSatisfy { $0.isToolManagedCache && !$0.isCleanupCandidate })
    let findings = RecommendationEngine.findings(entry: observed, classifications: classes.classifications)
    #expect(findings.map(\.kind) == [.toolMaintenance])
    #expect(!findings.contains { $0.kind == .review || $0.spotlight != nil })
    #expect(classes.classifications.first?.maintenanceCommand(for: root)?.hasSuffix(" cache prune") == true)
    #expect(try Classifier(locations: nil).inspect(observed).diagnostics.first?.code == .cacheBindingMissing)
    try FileManager.default.removeItem(at: root.appending("wheels-v7").url)
    _ = try f.directory("home/.cache/uv/wheels-v99/pypi")
    #expect(classifier.inspect(try entry(root)).diagnostics.first?.code == .managedSignatureUnconfirmed)
    _ = try f.directory("home/.cache/uv/wheels-v7/pypi")
    try FileManager.default.removeItem(at: root.appending(".lock").url)
    let outside = try f.file("outside.lock", "")
    #expect(outside.withCString { src in root.appending(".lock").withCString { symlink(src, $0) } } == 0)
    #expect(classifier.classify(try entry(root)).isEmpty)
}

@Test func playwrightRegistryNeedsCompletionAndExecutableFormat() throws {
    let f = try Fixture()
    defer { f.clean() }
    let userHome = try f.directory("home")
    let root = try managedPlaywright(f, "home/Library/Caches/ms-playwright")
    let classifier = try Classifier(locations: CacheLocations(userHome: userHome))
    #expect(classifier.classify(try entry(root)).map(\.id) == ["playwright.browsers"])
    let binary = root.appending(
        "chromium-1234/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
    try Data("not an executable".utf8).write(to: binary.url)
    #expect(classifier.inspect(try entry(root)).diagnostics.first?.code == .managedSignatureUnconfirmed)
    _ = try managedPlaywright(f, "home/Library/Caches/ms-playwright")
    try FileManager.default.removeItem(at: root.appending("chromium-1234/INSTALLATION_COMPLETE").url)
    #expect(classifier.classify(try entry(root)).isEmpty)
    _ = try managedPlaywright(f, "unrelated/ms-playwright")
    #expect(
        classifier.inspect(try entry(f.path("unrelated/ms-playwright"))).diagnostics.first?.code
            == .cacheBindingMissing)
    for (folder, executable) in [
        ("chromium-1234", "chrome-mac-x64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"),
        ("chromium_headless_shell-1234", "chrome-headless-shell-mac-arm64/chrome-headless-shell"),
        ("chromium_headless_shell-1234", "chrome-headless-shell-mac-x64/chrome-headless-shell"),
    ] {
        try FileManager.default.removeItem(at: root.appending("chromium-1234").url)
        let candidate = try f.file("home/Library/Caches/ms-playwright/" + folder + "/" + executable, "")
        try f.file("home/Library/Caches/ms-playwright/" + folder + "/INSTALLATION_COMPLETE", "")
        var header = Data(repeating: 0, count: 32)
        header.replaceSubrange(0..<8, with: [0xcf, 0xfa, 0xed, 0xfe, executable.contains("x64") ? 7 : 12, 0, 0, 1])
        header[12] = 2
        try header.write(to: candidate.url)
        #expect(candidate.withCString { chmod($0, 0o700) } == 0)
        #expect(classifier.classify(try entry(root)).map(\.id) == ["playwright.browsers"])
        try FileManager.default.removeItem(at: root.appending(folder).url)
        // Recreate the original subtree for the next iteration's removal.
        _ = try f.directory("home/Library/Caches/ms-playwright/chromium-1234")
    }
}

@Test func managedLocationOverridesAndDirectRemovalPolicyRespectBoundaries() throws {
    let f = try Fixture()
    defer { f.clean() }
    let userHome = try f.directory("home")
    let locations = CacheLocations(userHome: userHome, environment: ["XDG_CACHE_HOME": f.path("xdg").display])
    let root = try managedUV(f, "xdg/uv")
    let classifier = try Classifier(locations: locations)
    #expect(locations.uvCache == root)
    for target in [root, root.appending("archive-v0/retained-package"), root.parent] {
        #expect(throws: DirlumeError.self) { try classifier.assertDirectTrashAllowed([target]) }
    }
    try classifier.assertDirectTrashAllowed([root.parent.appending("uv-other"), f.path("ordinary")])
    let explicit = CacheLocations(
        userHome: userHome,
        environment: ["UV_CACHE_DIR": f.path("custom").display, "XDG_CACHE_HOME": f.path("ignored").display])
    #expect(explicit.uvCache == f.path("custom"))
    #expect(CacheLocations(userHome: userHome, environment: ["UV_CACHE_DIR": "relative"]).uvCache == nil)
    #expect(
        !CacheLocations(userHome: userHome, environment: ["PLAYWRIGHT_BROWSERS_PATH": "0"]).bindings.contains {
            $0.ruleID == "playwright.browsers"
        })
    let legacy = try Classifier(
        bindings: [.init(root: root.parent, family: "uv", provenance: "Legacy parent fixture")], locations: nil)
    #expect(legacy.classify(try entry(root)).map(\.id) == ["uv.cache"])
    #expect(throws: DirlumeError.self) {
        try legacy.assertDirectTrashAllowed([root.appending("archive-v0/retained-package")])
    }
}

@Test func inspectionDiagnosticsDistinguishOwnerSignatureAndBudget() throws {
    let f = try Fixture()
    defer { f.clean() }
    let classifier = try Classifier(locations: nil)
    let ordinary = try f.directory("ordinary")
    #expect(classifier.inspect(try entry(ordinary)).diagnostics.map(\.code) == [.noMatchingRole])
    let cache = try f.directory("unbound/_cacache")
    #expect(classifier.inspect(try entry(cache)).diagnostics.first?.code == .cacheBindingMissing)
    try f.file("project/package.json", "malformed")
    try f.file("project/node_modules/.package-lock.json", "{}")
    #expect(
        classifier.inspect(try entry(f.path("project/node_modules"))).diagnostics.first?.code
            == .projectContextMismatch)
    try f.file("python/pyproject.toml", "[project]\nname='fixture'")
    try f.file("python/.ruff_cache/CACHEDIR.TAG", "unrelated")
    #expect(
        classifier.inspect(try entry(f.path("python/.ruff_cache"))).diagnostics.first?.code == .structureUnconfirmed)
    let wide = try f.directory("wide")
    for n in 0..<520 { try f.file("wide/not-a-crate-\(n)", "") }
    let bound = try Classifier(
        bindings: [.init(root: wide, family: "rust", provenance: "Owned budget fixture", ruleID: "cargo.registry")],
        locations: nil)
    let result = bound.inspect(try entry(wide))
    #expect(result.classifications.isEmpty)
    #expect(result.diagnostics.first?.code == .inspectionBudgetReached)
    var unavailable = try entry(ordinary)
    unavailable.error = "Changed fixture"
    #expect(classifier.inspect(unavailable).diagnostics.first?.code == .metadataUnavailable)
    unavailable.error = nil
    unavailable.cloud = true
    #expect(classifier.inspect(unavailable).diagnostics.first?.code == .cloudScope)
}

@Test func wideProjectDiagnosticsNeverBorrowAnOuterProject() throws {
    let f = try Fixture()
    defer { f.clean() }
    try f.file("outer/package.json", "{}")
    for n in 0..<520 { try f.file("outer/nested/filler-\(n)", "") }
    try f.file("outer/nested/node_modules/.package-lock.json", "{}")
    let classifier = try Classifier(locations: nil)
    let e = try entry(f.path("outer/nested/node_modules"))
    #expect(classifier.classify(e).isEmpty)
    #expect(classifier.inspect(e).diagnostics.first?.code == .projectContextIncomplete)
}

@MainActor @Test func appRefusesManagedTrashPlanningAndInjectedExecutionBeforeMutation() async throws {
    let f = try Fixture()
    defer { f.clean() }
    let root = try managedUV(f, "data/uv-cache")
    let source = root.appending("archive-v0/retained-package")
    let model = try AppModel(support: f.root.appendingPathComponent("state"))
    model.preferences.bindings = [.init(root: root, family: "uv", provenance: "Owned shared cache", ruleID: "uv.cache")]
    let session = try FilesystemScanner(store: model.store).scan(roots: [root])
    model.session = session
    let observed = try #require(try model.store.entry(path: source, generation: session.id))
    let token = try Metadata.token(source)
    model.browser.entries = [observed]
    model.browser.selected = [observed.id]
    model.inspector.inspected = try #require(try model.store.entry(path: root, generation: session.id))
    model.inspector.classifications = try Classifier(bindings: model.preferences.bindings).classify(model.inspector.inspected!)
    #expect(model.selectionRequiresToolMaintenance)
    model.activity.planTrash([observed])
    await model.settle()
    #expect(!model.working && model.activity.pendingPlan == nil && model.error != nil)
    model.error = nil
    // Construct a plan outside the app policy to verify the execution boundary too.
    let plan = try PlanBuilder(protectedRoots: []).trash(entries: [observed], generation: session.id)
    model.activity.pendingPlan = plan
    model.activity.execute(plan)
    await model.settle()
    #expect(!model.working && model.error != nil)
    #expect(try Metadata.token(source) == token)
    #expect(try model.executor.records().isEmpty)
    #expect(model.session?.state == .completed)
}
