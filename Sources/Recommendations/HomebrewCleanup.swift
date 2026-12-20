// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import DirlumeCore
import Foundation

public struct HomebrewCleanupPreview: Codable, Sendable {
    public var executable: FilePath
    public var cache: FilePath
    public var collected: Date
    public var previewCommand: String
    public var cleanupCommand: String
    public var scope: String
    public var stdout: String
    public var stderr: String
    public var exitCode: Int32
    public var complete: Bool
    public var timedOut: Bool
    public var cancelled: Bool
    public var truncated: Bool
}

public enum HomebrewCleanup {
    public static let scope =
        "Homebrew may remove outdated downloads, old installed versions, logs and stale links outside this cache. Dependency autoremoval is disabled. Cleanup runs externally, without Dirlume Trash recovery. Downloads may be needed offline or unavailable later."
    public static var defaultExecutable: FilePath? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].map(FilePath.init).first {
            (try? Metadata.token($0).kind) == .file && $0.withCString { access($0, X_OK) == 0 }
        }
    }
    public static func quote(_ value: String) -> String { ShellQuoting.quote(value) }
    public static func command(executable: FilePath, cache: FilePath, dryRun: Bool) -> String {
        "/usr/bin/env -i "
            + environment(cache: cache).sorted { $0.key < $1.key }
            .map { $0.key + "=" + quote($0.value) }.joined(separator: " ")
            + " " + quote(executable.display) + " cleanup"
            + (dryRun ? " --dry-run" : "")
    }
    private static func environment(cache: FilePath) -> [String: String] {
        [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin",
            "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
            "HOMEBREW_CACHE": cache.display, "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1",
            "HOMEBREW_NO_AUTOREMOVE": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_COLOR": "1",
            "HOMEBREW_NO_INSTALL_FROM_API": "1",
        ]
    }
    public static func preview(
        executable: FilePath, cache: FilePath, cancellation: Cancellation = Cancellation()
    ) throws -> HomebrewCleanupPreview {
        guard executable.lossless, cache.lossless, (try Metadata.token(executable)).kind == .file,
            executable.withCString({ access($0, X_OK) == 0 })
        else { throw DirlumeError.message("Choose a local executable Homebrew file") }
        let fd = try Metadata.openDirectory(cache)
        close(fd)
        let result = try ProcessRunner.run(
            executable: executable.url, arguments: ["cleanup", "--dry-run"],
            environment: environment(cache: cache), timeout: 60, outputLimit: 2 * 1024 * 1024,
            cancellation: cancellation)
        return HomebrewCleanupPreview(
            executable: executable, cache: cache, collected: Date(),
            previewCommand: command(executable: executable, cache: cache, dryRun: true),
            cleanupCommand: command(executable: executable, cache: cache, dryRun: false), scope: scope,
            stdout: String(decoding: result.stdout, as: UTF8.self),
            stderr: String(decoding: result.stderr, as: UTF8.self),
            exitCode: result.exitCode, complete: result.complete, timedOut: result.timedOut,
            cancelled: result.cancelled, truncated: result.truncated)
    }
}
