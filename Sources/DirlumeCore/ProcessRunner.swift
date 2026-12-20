// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Darwin
import Foundation

public struct ProcessResult: Sendable {
    public var stdout: Data, stderr: Data, exitCode: Int32
    public var timedOut: Bool, cancelled: Bool, truncated: Bool
    public var complete: Bool { exitCode == 0 && !timedOut && !cancelled && !truncated }
}
public enum ProcessRunner {
    /// Drains both pipes while writing stdin, bounds retention, and never invokes a shell.
    public static func run(
        executable: URL, arguments: [String], input: Data = Data(), environment: [String: String] = [:],
        timeout: TimeInterval = 10, outputLimit: Int = 8 * 1024 * 1024, cancellation: Cancellation = Cancellation()
    ) throws -> ProcessResult {
        let process = Process()
        let out = Pipe()
        let err = Pipe()
        let source = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"].merging(
            environment
        ) { _, b in b }
        process.standardOutput = out
        process.standardError = err
        process.standardInput = source
        try process.run()
        let outFD = out.fileHandleForReading.fileDescriptor
        let errFD = err.fileHandleForReading.fileDescriptor
        let inFD = source.fileHandleForWriting.fileDescriptor
        for fd in [outFD, errFD, inFD] { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
        var stdout = Data()
        var stderr = Data()
        var offset = 0
        var inputClosed = false
        var truncated = false
        var timedOut = false
        var cancelled = false
        let start = Date()
        var terminated: Date?
        var openOut = true
        var openErr = true
        var buffer = [UInt8](repeating: 0, count: 65536)
        defer {
            try? out.fileHandleForReading.close()
            try? err.fileHandleForReading.close()
            try? source.fileHandleForWriting.close()
        }
        while process.isRunning || openOut || openErr {
            if process.isRunning
                && (Date().timeIntervalSince(start) > timeout || cancellation.isCancelled || Task.isCancelled)
            {
                timedOut = Date().timeIntervalSince(start) > timeout
                cancelled = cancellation.isCancelled || Task.isCancelled
                if terminated == nil {
                    process.terminate()
                    terminated = Date()
                }
                if let terminated, Date().timeIntervalSince(terminated) > 0.2 {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            if !inputClosed {
                if offset < input.count && process.isRunning {
                    // Poll before writes; helper protocol is bounded and the child does not close stdin early.
                    var p = pollfd(fd: inFD, events: Int16(POLLOUT), revents: 0)
                    if poll(&p, 1, 0) > 0 && p.revents & Int16(POLLOUT) != 0 {
                        _ = fcntl(inFD, F_SETNOSIGPIPE, 1)
                        let n = input.withUnsafeBytes {
                            write(inFD, $0.baseAddress!.advanced(by: offset), min(65536, input.count - offset))
                        }
                        if n > 0 { offset += n } else if errno != EAGAIN && errno != EINTR { offset = input.count }
                    }
                } else {
                    try? source.fileHandleForWriting.close()
                    inputClosed = true
                }
            }
            for fd in [outFD, errFD] {
                var reads = 0
                while reads < 16 {
                    let n = read(fd, &buffer, buffer.count)
                    reads += 1
                    if n > 0 {
                        if fd == outFD {
                            let available = max(0, outputLimit - stdout.count)
                            stdout.append(contentsOf: buffer.prefix(min(n, available)))
                            if n > available { truncated = true }
                        } else {
                            let available = max(0, 65536 - stderr.count)
                            stderr.append(contentsOf: buffer.prefix(min(n, available)))
                            if n > available { truncated = true }
                        }
                    } else {
                        if n == 0 { if fd == outFD { openOut = false } else { openErr = false } }
                        break
                    }
                }
            }
            // Do not wait indefinitely for a grandchild retaining the pipe.
            if !process.isRunning && Date().timeIntervalSince(start) > timeout + 1 {
                truncated = true
                break
            }
            if process.isRunning || openOut || openErr {
                var p = pollfd(fd: outFD, events: Int16(POLLIN), revents: 0)
                _ = poll(&p, 1, 5)
            }
        }
        process.waitUntilExit()
        return ProcessResult(
            stdout: stdout, stderr: stderr, exitCode: process.terminationStatus, timedOut: timedOut,
            cancelled: cancelled, truncated: truncated)
    }
}
