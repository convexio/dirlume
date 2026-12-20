// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import Foundation

/// Artifact role assigned by a rule. Raw values are the persisted/exported wire format.
public enum RuleCategory: String, Codable, Sendable, CaseIterable {
    case rebuildableOutput = "rebuildable_output"
    case reacquirableDependency = "reacquirable_dependency"
    case disposableCacheCandidate = "disposable_cache_candidate"
    case temporaryArtifact = "temporary_artifact"
    case applicationState = "application_state"
    case toolManagedCache = "tool_managed_cache"

    /// Categories that may produce a reviewed cleanup or exclusion finding.
    public var isCleanupCandidate: Bool {
        switch self {
        case .rebuildableOutput, .reacquirableDependency, .disposableCacheCandidate, .temporaryArtifact: true
        case .applicationState, .toolManagedCache: false
        }
    }
}

public enum RuleScope: String, Codable, Sendable {
    case project
    case boundGlobal = "bound_global"
    case boundApplication = "bound_application"
}

public enum ContextMatch: String, Codable, Sendable {
    case all, any
}

/// Per-file format checks that need real code; rules reference them by name.
public enum StructureValidator: String, Codable, Sendable, CaseIterable {
    /// Homebrew `<sha256>--<name>` download keys (regular files, no partial-download suffix).
    case homebrewDownloadKey = "homebrew_download_key"
    /// Regular ZIP (.jar/.zip), POM (.pom) or Go module (.mod) header evidence.
    case artifactHeader = "artifact_header"
}

/// Whole-root format checks that need real code; rules reference them by name.
public enum RuleValidator: String, Codable, Sendable, CaseIterable {
    case npmCacacheIntegrity = "npm_cacache_integrity"
    case pnpmV11Store = "pnpm_v11_store"
    case uvCacheLayout = "uv_cache_layout"
    case playwrightRegistry = "playwright_registry"
}

/// Locates one conventional cache root without running the owning tool.
public struct CacheLocator: Codable, Sendable {
    public struct Variable: Codable, Sendable {
        public var name: String
        /// Path appended to the variable's value before the locator's own `append`.
        public var append: String?
        /// Use only the first `:`-separated entry (GOPATH-style lists).
        public var firstListItem: Bool?
    }
    /// The first set variable wins; a set but non-absolute value disables the locator.
    public var env: [Variable]?
    /// The locator is skipped when any of these variables is set.
    public var unlessEnv: [String]?
    /// `~/`-relative path used when no variable is set; absent means no binding.
    public var fallback: String?
    public var append: String?
    public var provenance: String
    /// Provenance used instead when the root came from an environment variable.
    public var envProvenance: String?
}

/// Recognizes standard Chromium-style profile `Cache` subtrees below an owner directory.
public struct ProfileLocator: Codable, Sendable {
    public var owner: String
    public var provenance: String
}

/// A project boundary/owner marker and the content check its sibling file must pass.
public struct ProjectMarker: Codable, Sendable {
    public struct Check: Codable, Sendable {
        public var directory: Bool?
        public var jsonObject: Bool?
        public var containsAny: [String]?
        public var containsAll: [String]?
    }
    public var name: String
    /// Boundary markers establish the nearest project context.
    public var boundary: Bool
    /// Absent: any non-empty UTF-8 text file within the manifest bound.
    public var check: Check?
}

public struct Rule: Codable, Sendable {
    public var id: String, version: Int, family: String
    public var scope: RuleScope
    public var selector: String
    /// Required leaf name of a bound root.
    public var rootName: String?
    public var contextMarkers: [String]
    public var contextMatch: ContextMatch
    /// Dependency that must be declared in the nearest package.json (dependencies or devDependencies).
    public var requiresDependency: String?
    /// Read bound for context manifests.
    public var maxManifestBytes: Int
    public var structureAny: [String]
    public var structureValidator: StructureValidator?
    public var validator: RuleValidator?
    /// Evidence appended once the structure and validator are confirmed.
    public var signatureNote: String?
    public var category: RuleCategory
    public var regeneration: String
    /// User-facing title/guidance overriding the family/category defaults.
    public var title: String?
    public var guidance: String?
    /// Inert command template for the user's installed tool; `{root}` is replaced by the quoted root.
    public var maintenanceCommand: String?
    public var locators: [CacheLocator]?
    public var profileLocator: ProfileLocator?
}

public struct RulePack: Codable, Sendable {
    public static let schema = 2
    public var schemaVersion: Int
    public var packVersion: String
    public var projectMarkers: [ProjectMarker]
    public var rules: [Rule]

    /// Decodes and validates a pack. Unknown validators, categories or scopes fail decoding.
    public static func load(_ data: Data) throws -> RulePack {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let pack: RulePack
        do { pack = try decoder.decode(RulePack.self, from: data) } catch {
            throw DirlumeError.message("Invalid classification rules: \(error)")
        }
        try pack.validate()
        return pack
    }
    /// Encodes with the pack's snake_case field names.
    public static func encoder() -> JSONEncoder {
        let encoder = Codec.encoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }
    private func validate() throws {
        func fail(_ message: String) -> DirlumeError { .message("Invalid classification rules: " + message) }
        func relative(_ path: String) -> Bool { !path.hasPrefix("/") && !path.split(separator: "/").contains("..") }
        guard schemaVersion == Self.schema else { throw fail("unsupported schema \(schemaVersion)") }
        guard rules.count <= 128, Set(rules.map(\.id)).count == rules.count else {
            throw fail("too many or duplicate rules")
        }
        guard !projectMarkers.isEmpty, projectMarkers.allSatisfy({ !$0.name.isEmpty && !$0.name.contains("/") })
        else { throw fail("invalid project markers") }
        for rule in rules {
            guard relative(rule.selector), rule.structureAny.count <= 16, rule.structureAny.allSatisfy(relative) else {
                throw fail("\(rule.id) has an invalid selector or structure")
            }
            guard (1...65536).contains(rule.maxManifestBytes) else { throw fail("\(rule.id) manifest bound") }
            if rule.category == .toolManagedCache, rule.validator == nil {
                throw fail("\(rule.id) is tool-managed without a validator")
            }
            if rule.requiresDependency != nil, rule.scope != .project || !rule.contextMarkers.contains("package.json")
            {
                throw fail("\(rule.id) requires a dependency without a package.json project context")
            }
            if let command = rule.maintenanceCommand, !command.contains("{root}") {
                throw fail("\(rule.id) maintenance command lacks {root}")
            }
            let paths =
                (rule.locators ?? []).flatMap { [$0.fallback, $0.append] + ($0.env ?? []).map(\.append) }
                + [rule.profileLocator?.owner]
            if rule.scope == .project, rule.locators != nil || rule.profileLocator != nil {
                throw fail("\(rule.id) is project-scoped but has locators")
            }
            for case let path? in paths {
                let body = path.hasPrefix("~/") ? String(path.dropFirst(2)) : path
                guard relative(body), !body.isEmpty else { throw fail("\(rule.id) has an invalid locator path") }
            }
            for locator in rule.locators ?? [] {
                guard locator.fallback.map({ $0.hasPrefix("~/") }) ?? true else {
                    throw fail("\(rule.id) fallback must be home-relative")
                }
            }
            if let owner = rule.profileLocator?.owner, !owner.hasPrefix("~/") {
                throw fail("\(rule.id) profile owner must be home-relative")
            }
        }
    }
}

/// Glob syntax shared by selectors, markers and structure patterns.
extension String {
    var isGlobPattern: Bool { contains(where: { "*?[".contains($0) }) }
}
