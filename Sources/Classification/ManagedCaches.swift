// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import Foundation

public enum ToolCacheMaintenance {
    /// Inert guidance for an already installed CLI, from the rule's `maintenance_command`. Dirlume never runs it.
    public static func command(ruleID: String, root: FilePath) -> String? {
        guard root.lossless, !root.bytes.contains(0), let template = Classifier.bundledRule(ruleID)?.maintenanceCommand
        else { return nil }
        return template.replacingOccurrences(of: "{root}", with: ShellQuoting.quote(root.display))
    }
}

extension Classifier {
    private func localNode(_ path: FilePath, kind: EntryKind) -> Bool {
        guard let token = try? Metadata.token(path), token.kind == kind, !token.dataless,
            let fd = try? Metadata.openDirectory(kind == .directory ? path : path.parent)
        else { return false }
        close(fd)
        return true
    }
    func uvCacheEvidence(_ root: FilePath) -> ValidatorOutcome {
        guard localNode(root, kind: .directory) else { return ValidatorOutcome() }
        let tag = CacheDirectoryTag.signature
        guard localNode(root.appending(CacheDirectoryTag.name), kind: .file),
            (try? prefixBytes(root.appending(CacheDirectoryTag.name), tag.count)) == tag,
            localNode(root.appending(".lock"), kind: .file),
            localNode(root.appending("archive-v0"), kind: .directory)
        else { return ValidatorOutcome() }
        guard
            let wheels = ["wheels-v6", "wheels-v7"].first(where: {
                localNode(root.appending($0 + "/pypi"), kind: .directory)
                    || localNode(root.appending($0 + "/index"), kind: .directory)
            })
        else { return ValidatorOutcome() }
        return ValidatorOutcome(evidence: [
            "uv cache tag, regular lock, archive-v0 and \(wheels) bucket layout; other contents/version and integrity unverified"
        ])
    }
    func playwrightEvidence(_ root: FilePath) -> ValidatorOutcome {
        guard localNode(root, kind: .directory), localNode(root.appending(".links"), kind: .directory),
            let listing = try? Metadata.listing(root, limit: 64)
        else { return ValidatorOutcome() }
        for name in listing.names {
            let display = String(decoding: name, as: UTF8.self)
            let paths: [String]
            let prefix: String
            if display.hasPrefix("chromium_headless_shell-") {
                prefix = "chromium_headless_shell-"
                paths = [
                    "chrome-headless-shell-mac-arm64/chrome-headless-shell",
                    "chrome-headless-shell-mac-x64/chrome-headless-shell",
                ]
            } else if display.hasPrefix("chromium-") {
                prefix = "chromium-"
                paths = [
                    "chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing",
                    "chrome-mac-x64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing",
                ]
            } else {
                continue
            }
            let revision = display.dropFirst(prefix.count)
            guard !revision.isEmpty, revision.utf8.allSatisfy({ (48...57).contains($0) }) else { continue }
            let browser = root.appending(name)
            guard localNode(browser, kind: .directory),
                localNode(browser.appending("INSTALLATION_COMPLETE"), kind: .file)
            else { continue }
            for relative in paths {
                let binary = browser.appending(relative)
                guard localNode(binary, kind: .file), let token = try? Metadata.token(binary), token.mode & 0o111 != 0,
                    let header = try? prefixBytes(binary, 32), header.count == 32
                else { continue }
                let bytes = Array(header)
                guard Array(bytes[0..<4]) == [0xcf, 0xfa, 0xed, 0xfe], [7, 12].contains(bytes[4]),
                    Array(bytes[5..<8]) == [0, 0, 1], Array(bytes[12..<16]) == [2, 0, 0, 0]
                else { continue }
                return ValidatorOutcome(
                    evidence: [
                        "Playwright client-link registry, completed \(display) and macOS executable header; required revisions, payload integrity and other contents unverified"
                    ], limited: !listing.complete)
            }
        }
        return ValidatorOutcome(limited: !listing.complete)
    }

    /// App action policy: do not bypass cache locks/client registries through direct Trash.
    public func assertDirectTrashAllowed(_ targets: [FilePath], cancellation: Cancellation = Cancellation()) throws {
        let managed = rules.filter { $0.category == .toolManagedCache }
        var roots = Set<FilePath>()
        for binding in bindings {
            for rule in managed where binding.family == rule.family {
                if binding.ruleID == rule.id {
                    roots.insert(binding.root)
                } else if binding.ruleID == nil, !rule.selector.isGlobPattern {
                    roots.insert(binding.root.appending(rule.selector))
                }
            }
        }
        for root in roots.sorted() where targets.contains(where: { root.contains($0) || $0.contains(root) }) {
            try cancellation.check()
            guard let entry = try? Metadata.observe(root) else { continue }
            if let evidence = classify(entry).first(where: \.isToolManagedCache) {
                throw DirlumeError.message(
                    "Direct Trash overlaps \(evidence.friendlyTitle): \(root.display). Use the owning tool's maintenance commands instead."
                )
            }
        }
    }
}
