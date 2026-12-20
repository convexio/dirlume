// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import DirlumeCore
import Recommendations
import SwiftUI

struct HomebrewReviewContext: Identifiable, Sendable {
    var id = UUID()
    var entry: FileEntry
    var cache: FilePath { entry.path.parent }
}

struct HomebrewCleanupReviewView: View {
    var model: AppModel
    var context: HomebrewReviewContext
    var initialPreview: HomebrewCleanupPreview?
    @State private var executable = HomebrewCleanup.defaultExecutable
    @State private var preview: HomebrewCleanupPreview?
    @State private var busy = false
    @State private var failure: String?
    @State private var copied = false
    @State private var cancellation = Cancellation()
    private var protected: Bool {
        model.preferences.protectedRoots.contains {
            $0.contains(context.entry.path) || context.entry.path.contains($0)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Clean Up Homebrew Downloads").font(.title3.bold())
            Text(PathPresentation.abbreviated(context.cache)).lineLimit(1).truncationMode(.middle)
                .help(context.cache.display).textSelection(.enabled)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(
                        "\(ByteCountFormatter.string(fromByteCount: context.entry.allocatedTotal, countStyle: .file)) of downloaded packages. Run a preview to see what Homebrew itself would remove."
                    )
                    .help("The scanned size isn’t an estimate of what cleanup frees.")
                    Text(HomebrewCleanup.scope).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(executable.map { PathPresentation.abbreviated($0) } ?? "Choose your Homebrew executable")
                            .lineLimit(1).truncationMode(.middle).help(executable?.display ?? "")
                        Spacer()
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = false
                            panel.canChooseFiles = true
                            if panel.runModal() == .OK, let url = panel.url {
                                executable = FilePath(url)
                                preview = nil
                                copied = false
                            }
                        }.disabled(busy)
                    }
                    if busy { ProgressView("Asking Homebrew…").controlSize(.small) }
                    if let preview {
                        Text(
                            preview.complete
                                ? "Homebrew would remove:"
                                : "The preview didn’t finish (exit code \(preview.exitCode))"
                        )
                        .font(.headline)
                        ScrollView {
                            Text(preview.stdout.isEmpty ? "Nothing." : preview.stdout)
                                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        }
                        .frame(height: 180)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                        .help("Taken at \(preview.collected.formatted()). Preview again if things change.")
                        if !preview.stderr.isEmpty {
                            Text(preview.stderr).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                        if preview.timedOut || preview.truncated || preview.cancelled {
                            Text("Part of the result is missing. Copy the preview command and run it in Terminal.")
                                .foregroundStyle(.orange)
                        }
                        DisclosureGroup("Terminal commands") {
                            Text(preview.previewCommand).font(.system(.caption, design: .monospaced)).textSelection(
                                .enabled)
                            Text(preview.cleanupCommand).font(.system(.caption, design: .monospaced)).textSelection(
                                .enabled)
                        }
                    }
                    if protected {
                        Text(
                            "This folder is marked important, so the cleanup command isn’t offered."
                        )
                    }
                    if let failure { Text(failure).foregroundStyle(.red) }
                    if copied {
                        Label("Copied. Run it in Terminal, then rescan.", systemImage: "checkmark.circle").font(.caption)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Close") { model.suggestions.pendingHomebrewReview = nil }.keyboardShortcut(.cancelAction)
                Button("Copy Preview Command") {
                    if let executable {
                        copy(HomebrewCleanup.command(executable: executable, cache: context.cache, dryRun: true))
                    }
                }.disabled(executable == nil || busy)
                Spacer()
                Button("Preview") { runPreview() }.disabled(executable == nil || busy)
                Button("Copy Cleanup Command") { if let preview { copy(preview.cleanupCommand) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(preview?.complete != true || busy || protected)
                    .help("Dirlume doesn’t run the cleanup; you run it in Terminal.")
            }
        }.padding(20).frame(width: 620, height: preview == nil && initialPreview == nil ? 380 : 580)
            .onAppear {
                if let initialPreview {
                    executable = initialPreview.executable
                    preview = initialPreview
                }
            }
            .onDisappear { cancellation.cancel() }
    }
    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }
    private func runPreview() {
        guard let executable else { return }
        cancellation.cancel()
        let cancel = Cancellation()
        cancellation = cancel
        busy = true
        preview = nil
        failure = nil
        copied = false
        let cache = context.cache
        Task {
            let result = await Task.detached {
                try HomebrewCleanup.preview(executable: executable, cache: cache, cancellation: cancel)
            }.result
            guard !cancel.isCancelled, model.suggestions.pendingHomebrewReview?.id == context.id else { return }
            busy = false
            switch result {
            case .success(let value): preview = value
            case .failure(let error): failure = error.localizedDescription
            }
        }
    }
}
