// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CryptoKit
import DirlumeCore
import Foundation

/// Conventional locations are locators, not proof of ownership. Rules still validate structure.
/// Every locator is data in the rule pack (`locators`, `profile_locator`); none runs the owning tool.
public struct CacheLocations: Sendable {
    public var userHome: FilePath
    public var environment: [String: String]
    public init(userHome: FilePath, environment: [String: String] = [:]) {
        self.userHome = userHome
        self.environment = environment
    }
    public static var current: Self {
        Self(
            userHome: FilePath(FileManager.default.homeDirectoryForCurrentUser),
            environment: ProcessInfo.processInfo.environment)
    }
    private static var rules: [Rule] { (try? Classifier.bundled.get().rules) ?? [] }

    private static func absolute(_ value: String) -> FilePath? {
        value.hasPrefix("/") && !value.utf8.contains(0) ? FilePath(value) : nil
    }
    private func home(_ path: String) -> FilePath { userHome.appending(String(path.dropFirst(2))) }
    private static func appending(_ base: FilePath, _ path: String?) -> FilePath {
        guard let path, !path.isEmpty else { return base }
        return base.appending(path)
    }
    /// The locator's base (before its own `append`), whether it came from the environment, and the root.
    private func resolve(_ locator: CacheLocator) -> (base: FilePath, root: FilePath, fromEnvironment: Bool)? {
        if let unless = locator.unlessEnv, unless.contains(where: { environment[$0] != nil }) { return nil }
        let base: FilePath
        var fromEnvironment = false
        if let variable = (locator.env ?? []).first(where: { environment[$0.name] != nil }) {
            var value = environment[variable.name]!
            if variable.firstListItem == true { value = value.components(separatedBy: ":").first ?? "" }
            guard let path = Self.absolute(value) else { return nil }
            base = Self.appending(path, variable.append)
            fromEnvironment = true
        } else if let fallback = locator.fallback {
            base = home(fallback)
        } else {
            return nil
        }
        return (base, Self.appending(base, locator.append), fromEnvironment)
    }
    /// Base location of a rule's first locator, e.g. the Homebrew cache that contains `downloads`.
    public func locatorBase(ruleID: String) -> FilePath? {
        Self.rules.first { $0.id == ruleID }?.locators?.first.flatMap { resolve($0)?.base }
    }
    public var homebrewCache: FilePath? { locatorBase(ruleID: "homebrew.downloads") }
    public var uvCache: FilePath? { locatorBase(ruleID: "uv.cache") }
    /// Conventional per-user cache directories: ~/Library/Caches and the XDG cache home.
    public var userCacheRoots: [FilePath] {
        [
            userHome.appending("Library/Caches"),
            environment["XDG_CACHE_HOME"].flatMap(Self.absolute) ?? userHome.appending(".cache"),
        ]
    }

    private static func binding(_ root: FilePath, rule: Rule, source: String) -> CacheBinding {
        var binding = CacheBinding(root: root, family: rule.family, provenance: source, ruleID: rule.id)
        binding.id = UUID(stableHashOf: root.bytes + Data(rule.id.utf8))
        return binding
    }
    /// Recognize standard profile cache paths without enumerating profiles or reading profile state.
    public func profileBinding(for path: FilePath) -> CacheBinding? {
        guard path.name == "Cache" else { return nil }
        let profile = path.parent.name
        let numbered =
            profile.hasPrefix("Profile ") && !profile.dropFirst(8).isEmpty
            && profile.dropFirst(8).utf8.allSatisfy { (48...57).contains($0) }
        guard ["Default", "System Profile"].contains(profile) || numbered else { return nil }
        let owner = path.parent.parent
        for rule in Self.rules {
            guard let locator = rule.profileLocator, owner == home(locator.owner) else { continue }
            return Self.binding(path, rule: rule, source: locator.provenance)
        }
        return nil
    }
    public var bindings: [CacheBinding] {
        Self.rules.flatMap { rule in
            (rule.locators ?? []).compactMap { locator in
                resolve(locator).map {
                    Self.binding(
                        $0.root, rule: rule,
                        source: $0.fromEnvironment ? locator.envProvenance ?? locator.provenance : locator.provenance)
                }
            }
        }
    }
    public var fingerprint: String {
        let data = (try? Codec.encoder().encode(bindings)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
