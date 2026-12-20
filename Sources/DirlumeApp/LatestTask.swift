// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation

/// Keeps every main-actor task it starts until that task finishes, so callers (and tests) can await
/// quiescence instead of polling.
@MainActor final class TaskTracker {
    private var running: [UInt64: Task<Void, Never>] = [:]
    private var next: UInt64 = 0

    @discardableResult
    func track(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = next
        next &+= 1
        // The body starts after this synchronous registration completes on the main actor.
        let task = Task { @MainActor in
            await operation()
            self.running[id] = nil
        }
        running[id] = task
        return task
    }
    /// Awaits every tracked task, including ones started while waiting. Returns whether anything ran.
    @discardableResult
    func settle() async -> Bool {
        var waited = false
        while let task = running.values.first {
            waited = true
            await task.value
        }
        return waited
    }
}

/// Owns the newest run of one kind of main-actor work, such as a page query, an inspection or an analysis.
///
/// Starting a run, or calling `cancel()`, cancels the previous run. Cancellation stops awaiting work
/// cooperatively, but a detached blocking call (SQLite, filesystem metadata, subprocesses) still completes.
/// Runs therefore publish results only after `isCurrent(_:)` confirms on the main actor that nothing
/// superseded them.
@MainActor final class LatestTask {
    struct Token: Equatable, Sendable { fileprivate let value: UInt64 }
    private var latest = Token(value: 0)
    private var task: Task<Void, Never>?
    /// Superseded runs keep finishing their blocking work; `settle()` awaits them as well.
    private let runs = TaskTracker()

    func isCurrent(_ token: Token) -> Bool { token == latest }

    /// Cancels the current run; anything it computes afterwards is discarded.
    func cancel() {
        latest = Token(value: latest.value &+ 1)
        task?.cancel()
        task = nil
    }

    /// Awaits the current and any superseded runs. Returns whether anything ran.
    @discardableResult
    func settle() async -> Bool { await runs.settle() }

    /// Cancels any previous run and starts `operation`, which publishes only while `isCurrent(token)`.
    @discardableResult
    func run(_ operation: @escaping @MainActor (Token) async -> Void) -> Task<Void, Never> {
        cancel()
        let token = latest
        let task = runs.track {
            await operation(token)
            if self.isCurrent(token) { self.task = nil }
        }
        self.task = task
        return task
    }

    /// Runs `work` off the main actor and hands its result to `publish` only if this run is still current.
    @discardableResult
    func run<T: Sendable>(
        detached work: @escaping @Sendable () throws -> T,
        publish: @escaping @MainActor (Result<T, any Error>) -> Void
    ) -> Task<Void, Never> {
        run { token in
            let result = await Task.detached { Result<T, any Error> { try work() } }.value
            if self.isCurrent(token) { publish(result) }
        }
    }
}
