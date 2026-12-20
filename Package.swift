// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Dirlume", platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Dirlume", targets: ["DirlumeApp"]),
        .executable(name: "dirlume-cli", targets: ["DirlumeCLI"]),
        .library(name: "DirlumeCore", targets: ["DirlumeCore"]),
    ],
    targets: [
        // Both SQLite users compile against the SDK's <sqlite3.h> and link libsqlite3.
        .systemLibrary(name: "CSQLite"),
        .target(name: "DirlumeCore"),
        .target(name: "NativeIndex", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "FilesystemIndex", dependencies: ["DirlumeCore", "CSQLite", "NativeIndex"]),
        .target(name: "Classification", dependencies: ["DirlumeCore"], resources: [.process("Resources")]),
        .target(name: "DuplicateAnalysis", dependencies: ["DirlumeCore", "FilesystemIndex"]),
        .target(name: "BackupAudit", dependencies: ["DirlumeCore"], linkerSettings: [.linkedFramework("CoreServices")]),
        .target(name: "Recommendations", dependencies: ["DirlumeCore", "Classification", "BackupAudit"]),
        .target(name: "ActionPlanning", dependencies: ["DirlumeCore", "DuplicateAnalysis", "BackupAudit"]),
        .target(
            name: "Reporting",
            dependencies: ["DirlumeCore", "Classification", "BackupAudit", "ActionPlanning", "Recommendations"]),
        // Shared walk/classify/policy/report loops for the app and CLI.
        .target(
            name: "Analysis",
            dependencies: [
                "DirlumeCore", "FilesystemIndex", "Classification", "BackupAudit", "Recommendations", "Reporting",
            ]),
        .executableTarget(
            name: "DirlumeApp",
            dependencies: [
                "FilesystemIndex", "Classification", "DuplicateAnalysis", "BackupAudit", "Recommendations",
                "ActionPlanning", "Reporting", "Analysis",
            ]),
        .executableTarget(
            name: "DirlumeCLI",
            dependencies: [
                "FilesystemIndex", "Classification", "DuplicateAnalysis", "BackupAudit", "Recommendations",
                "ActionPlanning", "Reporting", "Analysis",
            ]),
        .testTarget(
            name: "DirlumeTests",
            dependencies: [
                "CSQLite", "FilesystemIndex", "Classification", "DuplicateAnalysis", "BackupAudit", "Recommendations",
                "ActionPlanning", "Reporting", "Analysis", "DirlumeApp", "DirlumeCLI",
            ]),
    ], swiftLanguageModes: [.v6])
