// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import DirlumeCore
import Foundation

public struct ClassificationEvidence: Codable, Sendable, Identifiable {
    public var id: String
    public var packVersion: String
    public var ruleVersion: Int
    public var family: String
    public var category: RuleCategory
    public var confidence: Confidence
    public var evidence: [String]
    public var regeneration: String
    public var modificationEvidence = "Unknown: no trusted freshness-bound regeneration receipt"
    public var risk = "Review contents, offline requirements and active applications before cleanup"
    public var reviewRequired = true
}
public struct CacheBinding: Codable, Sendable, Identifiable {
    public var id: UUID = UUID()
    public var root: FilePath
    public var family: String
    public var provenance: String
    public var ruleID: String?
    public var producerVersion: String?
    public init(
        root: FilePath, family: String, provenance: String, ruleID: String? = nil, producerVersion: String? = nil
    ) {
        self.root = root
        self.family = family
        self.provenance = provenance
        self.ruleID = ruleID
        self.producerVersion = producerVersion
    }
}
public struct Classifier: Sendable {
    public let rules: [Rule]
    public let packVersion: String
    public let bindings: [CacheBinding]
    private let exactBindings: [FilePath: [CacheBinding]]
    private let legacyBindings: [CacheBinding]
    private let projectNames: Set<String>
    private let projectNamePatterns: [String]
    private let locations: CacheLocations?
    private let markers: [ProjectMarker]
    private let exactBoundaries: Set<String>
    private let patternBoundaries: [String]
    /// Boundary markers plus every rule's owner markers: the only sibling names retained as project context.
    private let contextNames: [String]
    static let bundledURL = Bundle.module.url(forResource: "rules", withExtension: "json")
    static let bundled = Result {
        guard let url = bundledURL else {
            throw DirlumeError.message("Bundled classification rules are missing")
        }
        return try RulePack.load(Data(contentsOf: url))
    }
    private static let bundledByID: [String: Rule] = Dictionary(
        ((try? bundled.get().rules) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    /// `pack_version` of the bundled rules; "unavailable" if they cannot be decoded.
    public static var bundledPackVersion: String { (try? bundled.get().packVersion) ?? "unavailable" }
    /// A bundled rule by ID, for presentation of stored evidence.
    public static func bundledRule(_ id: String) -> Rule? { bundledByID[id] }
    public init(bindings: [CacheBinding] = [], locations: CacheLocations? = .current) throws {
        try self.init(pack: Self.bundled.get(), bindings: bindings, locations: locations)
    }
    init(pack p: RulePack, bindings: [CacheBinding] = [], locations: CacheLocations? = nil) {
        rules = p.rules
        packVersion = p.packVersion
        self.bindings = bindings + (locations?.bindings ?? [])
        self.locations = locations
        exactBindings = Dictionary(grouping: self.bindings.filter { $0.ruleID != nil }, by: \.root)
        legacyBindings = self.bindings.filter { $0.ruleID == nil }
        let leaves = p.rules.filter { $0.scope == .project }.compactMap {
            $0.selector.split(separator: "/").last.map(String.init)
        }
        projectNames = Set(leaves.filter { !$0.isGlobPattern })
        projectNamePatterns = leaves.filter(\.isGlobPattern)
        markers = p.projectMarkers
        let boundaries = p.projectMarkers.filter(\.boundary).map(\.name)
        exactBoundaries = Set(boundaries.filter { !$0.isGlobPattern })
        patternBoundaries = boundaries.filter(\.isGlobPattern)
        contextNames = boundaries + Set(p.rules.flatMap(\.contextMarkers)).subtracting(boundaries).sorted()
    }
    /// Cheap over-approximation only; callers still obtain fresh metadata and
    /// evaluate owner/context/signature evidence before accepting any match.
    public func isCandidate(_ path: FilePath) -> Bool {
        let name = path.name
        return projectNames.contains(name) || projectNamePatterns.contains { glob($0, name) }
            || exactBindings[path] != nil || legacyBindings.contains { $0.root.contains(path) }
            || locations?.profileBinding(for: path) != nil
    }
    private func glob(_ pattern: String, _ text: String) -> Bool {
        if !pattern.isGlobPattern { return pattern.utf8.elementsEqual(text.utf8) }
        if !pattern.contains("/"), !text.contains("/") { return fnmatch(pattern, text, 0) == 0 }
        let p = pattern.split(separator: "/").map(String.init)
        let t = text.split(separator: "/").map(String.init)
        guard p.count <= 64, t.count <= 64 else { return false }
        // Memo over (pattern index, text index): -1 unknown, 0 false, 1 true.
        let width = t.count + 1
        var memo = [Int8](repeating: -1, count: (p.count + 1) * width)
        var budget = 8192
        func match(_ i: Int, _ j: Int) -> Bool {
            budget -= 1
            guard budget > 0 else { return false }
            if i == p.count { return j == t.count }
            let key = i * width + j
            if memo[key] >= 0 { return memo[key] == 1 }
            let value: Bool
            if p[i] == "**" {
                value = match(i + 1, j) || (j < t.count && match(i, j + 1))
            } else {
                value = j < t.count && fnmatch(p[i], t[j], 0) == 0 && match(i + 1, j + 1)
            }
            memo[key] = value ? 1 : 0
            return value
        }
        return match(0, 0)
    }
    private func relative(_ child: FilePath, to parent: FilePath) -> String? {
        guard parent.contains(child), parent != child, child.lossless else { return nil }
        return String(
            decoding: child.bytes.dropFirst(parent.bytes.count + (parent.bytes.last == 47 ? 0 : 1)), as: UTF8.self)
    }
    private func validMarker(_ name: String, at parent: FilePath, limit: Int) -> Bool {
        let check = markers.first { glob($0.name, name) }?.check
        return ProjectMarker.Check.accepts(check, path: parent.appending(name), limit: limit)
    }
    private func structure(
        _ root: FilePath, patterns: [String], budget: inout Int, validator: StructureValidator?
    ) -> [String] {
        func valid(_ p: FilePath) -> Bool {
            guard let t = try? Metadata.token(p), !t.dataless, t.kind != .symlink,
                let parent = try? Metadata.openDirectory(p.parent)
            else { return false }
            close(parent)
            // Built-in format checks keyed by file name apply to every rule.
            let display = p.name
            if display == CacheDirectoryTag.name {
                let signature = CacheDirectoryTag.signature
                guard t.kind == .file, (try? prefixBytes(p, signature.count)) == signature else { return false }
            }
            if display.hasSuffix(".class") {
                guard let header = try? prefixBytes(p, 4), header == Data([0xca, 0xfe, 0xba, 0xbe]) else {
                    return false
                }
            }
            if display.hasSuffix(".pyc") {
                guard t.kind == .file, p.lossless, let header = try? prefixBytes(p, 16),
                    let sourceName = CPythonBytecode.sourceName(cacheName: display, header: header),
                    (try? Metadata.token(root.parent.appending(sourceName)).kind) == .file
                else { return false }
            }
            return validator?.accepts(p, token: t, classifier: self) ?? true
        }
        // Exact signatures do not depend on a large directory's enumeration order.
        let literals = patterns.filter { !$0.isGlobPattern }
        var found: [String] = []
        for literal in literals where budget > 0 {
            budget -= 1
            if valid(root.appending(literal)) { found.append(literal) }
            if found.count >= 3 { return found }
        }
        let patterns = patterns.filter { !literals.contains($0) }
        guard !patterns.isEmpty else { return found }
        // Globstar is a bounded tree walk; it never opens payloads or follows links.
        var pending: [(FilePath, String, Int)] = [(root, "", 0)]
        while let (dir, prefix, depth) = pending.popLast(), budget > 0 {
            guard let listing = try? Metadata.listing(dir, limit: min(512, budget)) else { continue }
            // Keep useful evidence from a wide directory; disclose the incomplete inspection.
            defer { if !listing.complete { budget = 0 } }
            for name in listing.names {
                budget -= 1
                if budget < 0 { break }
                let display = String(decoding: name, as: UTF8.self)
                let rel = prefix + display
                let p = dir.appending(name)
                guard let t = try? Metadata.token(p), !t.dataless, t.kind != .symlink else { continue }
                let matches = patterns.contains { glob($0, rel) }
                if matches && valid(p) {
                    found.append(rel)
                    if found.count >= 3 { return found }
                }
                if t.kind == .directory && depth < 5 { pending.append((p, rel + "/", depth + 1)) }
            }
        }
        return found
    }
    func prefixBytes(_ path: FilePath, _ count: Int) throws -> Data {
        let t = try Metadata.token(path)
        guard !t.dataless else { throw DirlumeError.message("Cloud content not inspected") }
        let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK) }
        guard fd >= 0 else { throw Metadata.posix("Inspect signature") }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, ChangeToken(s) == t else { throw DirlumeError.message("Signature changed") }
        var b = [UInt8](repeating: 0, count: count)
        let n = read(fd, &b, count)
        guard n >= 0, fstat(fd, &s) == 0, ChangeToken(s) == t else { throw DirlumeError.message("Signature changed") }
        return Data(b.prefix(n))
    }
    public func classify(_ entry: FileEntry) -> [ClassificationEvidence] {
        evaluate(entry, includeDiagnostics: false).classifications
    }
    public func inspect(_ entry: FileEntry) -> ClassificationInspection {
        evaluate(entry, includeDiagnostics: true)
    }
    private func evaluate(_ entry: FileEntry, includeDiagnostics: Bool) -> ClassificationInspection {
        var notes: [ClassificationDiagnostic] = []
        func note(_ code: DiagnosticCode, _ message: String, rule: String? = nil) {
            if includeDiagnostics { notes.append(.init(code: code, ruleID: rule, message: message)) }
        }
        func finish(_ classes: [ClassificationEvidence]) -> ClassificationInspection {
            guard includeDiagnostics else { return .init(classifications: classes, diagnostics: []) }
            let ids = Set(classes.map(\.id))
            let diagnostics =
                classes.isEmpty
                ? notes
                : notes.filter {
                    $0.code == .inspectionBudgetReached && $0.ruleID.map { ids.contains($0) } == true
                }
            return .init(classifications: classes, diagnostics: diagnostics)
        }
        guard entry.kind == .directory else {
            note(.notDirectory, "Artifact classification currently inspects directory roles.")
            return finish([])
        }
        guard !entry.cloud, entry.error == nil else {
            note(
                entry.cloud ? .cloudScope : .metadataUnavailable,
                "Current local metadata is unavailable or changed; content was not inspected.")
            return finish([])
        }
        let needsProject =
            projectNames.contains(entry.path.name) || projectNamePatterns.contains { glob($0, entry.path.name) }
        var candidates = (exactBindings[entry.path] ?? []) + legacyBindings
        if let profile = locations?.profileBinding(for: entry.path),
            !candidates.contains(where: { $0.ruleID == profile.ruleID })
        {
            candidates.append(profile)
        }
        guard needsProject || !candidates.isEmpty else {
            if includeDiagnostics {
                let possible = rules.filter {
                    $0.scope != .project && $0.selector.split(separator: "/").last.map(String.init) == entry.path.name
                }
                note(
                    possible.isEmpty ? .noMatchingRole : .cacheBindingMissing,
                    possible.isEmpty
                        ? "No supported artifact name or discovered/bound cache role matches this location."
                        : "This name resembles a supported cache, but its owner location is not discovered or explicitly bound; a name alone is insufficient."
                )
            }
            return finish([])
        }
        var contexts: [(FilePath, [String])] = []
        var current = entry.path.parent
        // The nearest boundary applies even when its manifest is malformed or unrelated.
        for _ in 0..<(needsProject ? 32 : 0) {
            guard let listing = try? Metadata.listing(current, limit: 512), listing.complete else {
                note(
                    .projectContextIncomplete,
                    "Nearest project context could not be fully inspected within the directory limit; outer contexts were not borrowed."
                )
                break
            }
            let names = listing.names
            let markerNames = names.map { String(decoding: $0, as: UTF8.self) }.filter { n in
                exactBoundaries.contains(n) || patternBoundaries.contains { fnmatch($0, n, 0) == 0 }
            }
            if !markerNames.isEmpty {
                // Retain only owner-marker names: evidence must not disclose unrelated siblings.
                contexts.append(
                    (
                        current,
                        names.map { String(decoding: $0, as: UTF8.self) }.filter { n in
                            contextNames.contains { glob($0, n) }
                        }
                    ))
                break
            }
            if current == current.parent { break }
            current = current.parent
        }
        if needsProject && contexts.isEmpty && notes.isEmpty {
            note(
                .projectContextMissing,
                "No nearest supported project boundary was established; the folder name alone is insufficient.")
        }
        var results: [ClassificationEvidence] = []
        for rule in rules {
            var evidence: [String] = []
            var eligible = false
            if rule.scope == .project, let (root, markers) = contexts.first, let rel = relative(entry.path, to: root),
                glob(rule.selector, rel)
            {
                let checks = rule.contextMarkers.map { required in
                    markers.contains { glob(required, $0) && validMarker($0, at: root, limit: rule.maxManifestBytes) }
                }
                let valid = rule.contextMatch == .any ? checks.contains(true) : checks.allSatisfy { $0 }
                guard valid else {
                    note(
                        .projectContextMismatch,
                        "The nearest project does not provide valid owner markers for this rule.", rule: rule.id)
                    continue
                }
                if let dependency = rule.requiresDependency {
                    guard
                        let data = try? BoundedRead.data(
                            root.appending("package.json"), limit: rule.maxManifestBytes),
                        let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                    else {
                        note(
                            .projectContextMismatch, "The nearest package manifest could not be validated.",
                            rule: rule.id)
                        continue
                    }
                    let dependencies = (manifest["dependencies"] as? [String: Any] ?? [:]).merging(
                        manifest["devDependencies"] as? [String: Any] ?? [:]
                    ) { a, _ in a }
                    guard dependencies[dependency] != nil else {
                        note(
                            .producerDependencyMissing,
                            "The required framework dependency was not established in the nearest manifest.",
                            rule: rule.id)
                        continue
                    }
                }
                eligible = true
                evidence = ["Nearest project: \(root.display)", "Context: \(markers.joined(separator:", "))"]
            } else if rule.scope != .project {
                for binding in candidates where binding.family == rule.family {
                    let exact = binding.ruleID == rule.id && binding.root == entry.path
                    let relativeMatch =
                        binding.ruleID == nil
                        && relative(entry.path, to: binding.root).map { glob(rule.selector, $0) } == true
                    guard exact || relativeMatch else { continue }
                    eligible = true
                    evidence = ["Cache location: \(binding.provenance)", "Cache role root: \(binding.root.display)"]
                    break
                }
            }
            guard eligible else { continue }
            if let name = rule.rootName, entry.path.name != name { continue }
            var budget = 1024
            var matches = structure(
                entry.path, patterns: rule.structureAny, budget: &budget, validator: rule.structureValidator)
            guard !matches.isEmpty else {
                note(
                    budget <= 0 ? .inspectionBudgetReached : .structureUnconfirmed,
                    "No supported structural signature was confirmed in the bounded inspection; absent, unreadable or unsupported contents remain unresolved.",
                    rule: rule.id)
                continue
            }
            if let validator = rule.validator {
                let outcome = validator.validate(entry.path, matches: matches, classifier: self)
                guard let confirmed = outcome.evidence else {
                    let failure = validator.failure(limited: outcome.limited)
                    note(failure.code, failure.message, rule: rule.id)
                    continue
                }
                matches += confirmed
                if outcome.limited { budget = 0 }
            }
            if let signature = rule.signatureNote { matches.append(signature) }
            evidence += matches.map { "Structural role: \($0)" }
            if budget <= 0 {
                evidence.append("Inspection budget reached; contents remain partially inspected")
                note(
                    .inspectionBudgetReached,
                    "Only part of this recognized location was inspected; contents and regeneration still require review.",
                    rule: rule.id)
            }
            var classification = ClassificationEvidence(
                id: rule.id, packVersion: packVersion, ruleVersion: rule.version, family: rule.family,
                category: rule.category, confidence: .medium, evidence: evidence, regeneration: rule.regeneration)
            switch rule.category {
            case .applicationState:
                classification.risk =
                    "May contain unique locally installed or unpublished artifacts; recognition is not a cleanup recommendation"
            case .toolManagedCache:
                classification.risk =
                    "Direct modification bypasses tool cache locks or client registries; use the owning tool's maintenance workflow"
            default: break
            }
            results.append(classification)
        }
        if results.isEmpty && notes.isEmpty {
            note(
                needsProject ? .projectRoleMismatch : .cacheRoleUnconfirmed,
                needsProject
                    ? "No supported artifact role was confirmed at this location relative to the nearest owner boundary."
                    : "The configured location did not establish a supported cache role at this path.")
        }
        return finish(results)
    }
}

extension ClassificationEvidence {
    public var isToolManagedCache: Bool { category == .toolManagedCache }
    public func maintenanceCommand(for root: FilePath) -> String? {
        ToolCacheMaintenance.command(ruleID: id, root: root)
    }
    public var isCleanupCandidate: Bool { category.isCleanupCandidate }
    public var friendlyTitle: String {
        if let title = Classifier.bundledRule(id)?.title { return title }
        let tool =
            [
                "javascript": "JavaScript", "dotnet": ".NET", "intellij": "IntelliJ", "xcode": "Xcode",
                "homebrew": "Homebrew",
            ][family]
            ?? family.capitalized
        let role =
            switch category {
            case .rebuildableOutput: "build output"
            case .reacquirableDependency: "downloaded dependencies"
            case .disposableCacheCandidate: "cache"
            case .temporaryArtifact: "temporary files"
            case .applicationState, .toolManagedCache: "recognized files"
            }
        return tool + " " + role
    }
    public var friendlyRegeneration: String {
        if let guidance = Classifier.bundledRule(id)?.guidance { return guidance }
        return switch category {
        case .rebuildableOutput:
            "Usually rebuilt by its tool. Confirm that source files and the toolchain are available before cleanup."
        case .reacquirableDependency:
            "Usually downloaded again. Check network access, versions and offline needs before cleanup."
        case .disposableCacheCandidate:
            "Recognized cache files. Review the owning application and close it before cleanup."
        case .temporaryArtifact: "Recognized temporary files. Check that no active task still needs them."
        case .applicationState, .toolManagedCache: "Inspect the evidence and contents before choosing a change."
        }
    }
}
