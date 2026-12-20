// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    static weak var model: AppModel?
    private var quitting = false
    func application(_ application: NSApplication, open urls: [URL]) {
        Self.model?.scanner.openLocations(urls)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.scanner.scanning || model.working else { return .terminateNow }
        guard !quitting else { return .terminateLater }
        quitting = true
        model.cancelAll()
        model.status = "Stopping safely before quitting…"
        Task {
            while model.scanner.scanning || model.working { try? await Task.sleep(for: .milliseconds(50)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
