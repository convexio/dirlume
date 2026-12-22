// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import ActionPlanning
import Analysis
import BackupAudit
import Classification
import Darwin
import DirlumeCore
import DuplicateAnalysis
import FilesystemIndex
import Foundation
import Recommendations
import Reporting

@main struct DirlumeCLI {
    static func main() {
        func help() {
            print(
                """
                Dirlume 1.0.0 — local disk and backup evidence
                Usage:
                  dirlume scan --database PATH [-x] [-t 0…32] [--progress] ROOT…
                  dirlume list --database PATH [--generation N] [--parent ID] [--largest] [--limit 1…500]
                  dirlume issues --database PATH [--generation N] [--limit 1…1000]
                  dirlume inspect [--no-discovery] [--bind-cache RULE=/absolute/path] PATH…
                  dirlume rules
                  dirlume classify --database PATH [--generation N] [--no-discovery] [--bind-cache RULE=/absolute/path] [--jsonl] [--profile]
                  dirlume brew-cleanup-preview --brew /absolute/path [--cache /absolute/path]
                  dirlume duplicates --database PATH [--generation N]
                  dirlume report --database PATH --output PATH [--generation N] [--no-discovery] [--bind-cache RULE=/absolute/path] [--markdown] [--full-paths]
                  dirlume benchmark --database NEW_PATH [--count 1…5000000]
                  dirlume tm-status
                  dirlume version
                  dirlume completions <bash|zsh|fish>
                  dirlume help
                Actions are reviewed in the native app. The CLI does not execute cleanup plans.
                inspect emits JSON lines with bounded context/signature evidence for named locations; no full tree scan or folder totals.
                Conventional cache locations are discovered without running tools; rules still require structure. --no-discovery disables those locators.
                Repeat --bind-cache for custom exact cache roles. brew-cleanup-preview only runs Homebrew cleanup with --dry-run.
                report reads classifications stored for the same rule pack, bindings and discovery as classify (or the app).
                scan always keeps each root on its own filesystem; -x/--one-file-system is accepted for clarity and changes nothing.
                Invalid or out-of-range numeric values are usage errors (exit status 2).
                """)
        }
        var parser = Arguments(CommandLine.arguments.dropFirst())
        var args: [String] { parser.remaining }
        func option(_ name: String) throws -> String? { try parser.option(name) }
        func number<T: FixedWidthInteger>(_ name: String, in range: ClosedRange<T>) throws -> T? {
            try parser.number(name, in: range)
        }
        func flag(_ name: String) -> Bool { parser.flag(name) }
        func required(_ name: String) throws -> String { try parser.required(name) }
        func output<T: Encodable>(_ value: T, compact: Bool = false) throws {
            let encoder = Codec.encoder()
            if compact { encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes] }
            print(String(decoding: try encoder.encode(value), as: UTF8.self))
        }
        let cancellation = Cancellation()
        var interrupts: [DispatchSourceSignal] = []
        defer { for source in interrupts { source.cancel() } }
        do {
            guard !args.isEmpty else {
                help()
                exit(0)
            }
            let command = parser.remaining.removeFirst()
            // Signals become cooperative cancellation; a scan also stops on SIGTERM
            // so its partial observations are published as a cancelled generation.
            for number in command == "scan" ? [SIGINT, SIGTERM] : [SIGINT] {
                interrupts.append(cancelOnSignal(number, cancellation))
            }
            if command == "version" {
                try output(Versions.current)
                exit(0)
            }
            if command == "--help" || command == "help" {
                help()
                exit(0)
            }
            if command == "completions" {
                guard args.count == 1 else {
                    throw UsageError(errorDescription: "completions requires one shell argument: bash, zsh, or fish")
                }
                print(try ShellCompletions.script(for: args[0]))
                exit(0)
            }
            if command == "tm-status" {
                try output(TimeMachineAudit.status(cancellation: cancellation))
                exit(0)
            }
            if command == "rules" {
                print(String(decoding: try RulePack.encoder().encode(Classifier().rules), as: UTF8.self))
                exit(0)
            }
            if command == "brew-cleanup-preview" {
                let executable = try required("--brew")
                let cache = try option("--cache") ?? CacheLocations.current.homebrewCache?.display
                guard executable.hasPrefix("/"), let cache, cache.hasPrefix("/"), args.isEmpty else {
                    throw DirlumeError.message("Supply an absolute Homebrew executable and cache location")
                }
                let preview = try HomebrewCleanup.preview(
                    executable: FilePath(executable), cache: FilePath(cache), cancellation: cancellation)
                try output(preview)
                exit(preview.complete ? 0 : 1)
            }
            var bindings: [CacheBinding] = []
            let locations: CacheLocations? = flag("--no-discovery") ? nil : .current
            if command == "inspect" || command == "classify" || command == "report" {
                bindings = try parser.cacheBindings(rules: Classifier().rules)
            }
            if command == "inspect" {
                guard !args.isEmpty, !args.contains(where: { $0.hasPrefix("-") }) else {
                    throw DirlumeError.message("Supply paths after inspect and any cache bindings")
                }
                let classifier = try Classifier(bindings: bindings, locations: locations)
                for path in args {
                    try cancellation.check()
                    let entry = try Metadata.observe(FilePath(path))
                    let inspected = classifier.inspect(entry)
                    try output(
                        Inspection(
                            entry: entry, classifications: inspected.classifications, diagnostics: inspected.diagnostics
                        ), compact: true)
                }
                exit(0)
            }
            let database = try required("--database")
            let generationArgument = try number("--generation", in: Int64(1)...Int64.max)
            let classificationKind = AnalysisKind.classification(bindings: bindings, locations: locations)
            if command == "benchmark" {
                let count = try number("--count", in: 1...5_000_000) ?? 1_000_000
                try Benchmark.run(
                    store: IndexStore(path: URL(fileURLWithPath: database)), count: count, cancellation: cancellation)
                exit(0)
            }
            if command == "scan" {
                let workers = try number("--threads", in: 0...32) ?? number("-t", in: 0...32) ?? 0
                // Accepted no-op: every root already stays on its own filesystem.
                _ = flag("-x")
                _ = flag("--one-file-system")
                let showProgress = flag("--progress") || isatty(STDERR_FILENO) == 1
                guard !args.isEmpty, !args.contains(where: { $0.hasPrefix("-") }) else {
                    throw DirlumeError.message("Supply folder roots after --database")
                }
                let store = try IndexStore(path: URL(fileURLWithPath: database))
                let session = try FilesystemScanner(store: store).scan(
                    roots: args.map(FilePath.init), options: ScanOptions(workers: workers), cancellation: cancellation
                ) { value in
                    guard showProgress else { return }
                    let totals = value.session.statistics ?? ScanStatistics()
                    let bytes = ByteCountFormatter.string(fromByteCount: totals.allocatedBytes, countStyle: .file)
                    let rate =
                        value.phase == .scanning && value.itemsPerSecond > 0
                        ? " · \(Int(value.itemsPerSecond).formatted()) items/s" : ""
                    let path =
                        value.phase == .scanning
                        ? " · "
                            + PathPresentation.shortened(PathPresentation.abbreviated(value.current), characters: 80)
                        : ""
                    let text =
                        "\(value.detail) · \(totals.files.formatted()) files · \(totals.directories.formatted()) folders · \(bytes) allocated\(totals.totalsFinalized ? "" : " (provisional)") · \(Int(value.elapsed))s\(rate) · \(value.session.errors) errors · \(totals.filesystemBoundaries) filesystem boundaries skipped\(path)\n"
                    FileHandle.standardError.write(Data(text.utf8))
                }
                try output(session)
                exit(session.state == .cancelled ? 130 : session.state == .failed ? 1 : 0)
            }
            // Validate before opening the index; list pages are capped at 500 by the store.
            let parent = try command == "list" ? number("--parent", in: Int64(0)...Int64.max) : nil
            let limit =
                try ["list", "issues"].contains(command)
                ? number("--limit", in: 1...(command == "list" ? 500 : 1000)) ?? 200 : 200
            let store = try IndexStore(path: URL(fileURLWithPath: database))
            guard
                let session = try store.sessions().first(where: {
                    generationArgument == nil || $0.id == generationArgument
                })
            else { throw DirlumeError.message("No selected scan generation") }
            switch command {
            case "issues":
                guard args.isEmpty else { throw UsageError(errorDescription: "Unknown issues argument") }
                try output(store.collectionIssues(generation: session.id, limit: limit))
            case "list":
                let largest = flag("--largest")
                var q = EntryQuery(generation: session.id, parentID: parent)
                q.largest = largest
                q.limit = limit
                try output(store.page(q).entries)
            case "classify":
                let jsonl = flag("--jsonl")
                let profile = flag("--profile")
                let started = ProcessInfo.processInfo.systemUptime
                guard args.isEmpty else { throw DirlumeError.message("Unknown classify argument") }
                let pipeline = ClassificationPipeline(
                    store: store, session: session, classifier: try Classifier(bindings: bindings, locations: locations),
                    classificationKind: classificationKind)
                let totalsFinalized = session.statistics?.totalsFinalized ?? (session.state == .completed)
                let outcome = try pipeline.run(
                    cancellation: cancellation,
                    onEntry: { entry, evidence, _ in
                        guard jsonl, !evidence.isEmpty else { return }
                        try output(
                            Inspection(entry: entry, classifications: evidence, totalsFinalized: totalsFinalized),
                            compact: true)
                    })
                if profile {
                    let total = ProcessInfo.processInfo.systemUptime - started
                    let p = outcome.profile
                    let timings = [
                        "totalSeconds": total, "metadataSeconds": p.metadataSeconds, "ruleSeconds": p.ruleSeconds,
                        "persistenceSeconds": p.persistenceSeconds, "outputSeconds": p.callbackSeconds,
                        "indexAndFilteringSeconds": max(
                            0, total - p.metadataSeconds - p.ruleSeconds - p.persistenceSeconds - p.callbackSeconds),
                    ]
                    FileHandle.standardError.write(try Codec.encoder().encode(timings))
                    FileHandle.standardError.write(Data([10]))
                }
                let c = outcome.counters
                try output(
                    [
                        "matches": c.matches, "locations": c.locations, "staleLocations": c.staleLocations,
                        "candidateLocations": c.candidateLocations, "skippedLocations": c.skippedLocations,
                    ], compact: jsonl)
            case "duplicates":
                try output(
                    IndexedDuplicateAnalyzer.analyze(store: store, generation: session.id, cancellation: cancellation))
            case "report":
                let destination = URL(fileURLWithPath: try required("--output"))
                try ReportExport(classificationKind: classificationKind).write(
                    store: store, session: session, destination: destination, markdown: flag("--markdown"),
                    redact: !flag("--full-paths"), cancellation: cancellation)
            default: throw DirlumeError.message("Unknown command; run dirlume help")
            }
        } catch is CancellationError { exit(130) } catch let error as UsageError {
            FileHandle.standardError.write(
                Data(((error.errorDescription ?? "Usage error") + "; run dirlume help\n").utf8))
            exit(2)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }

    }
    /// Nonisolated so the handler does not inherit `main`'s main-actor isolation; it runs on a global queue.
    nonisolated private static func cancelOnSignal(_ number: Int32, _ cancellation: Cancellation)
        -> DispatchSourceSignal
    {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { cancellation.cancel() }
        source.resume()
        return source
    }
}
