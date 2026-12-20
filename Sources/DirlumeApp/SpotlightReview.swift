// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import DirlumeCore
import Recommendations
import SwiftUI

struct SpotlightReviewContext: Identifiable, Sendable {
    var id = UUID()
    var entry: FileEntry
    var finding: Recommendation
}

struct SpotlightInspectorView: View {
    var model: AppModel
    private var suggestions: SuggestionsModel { model.suggestions }
    var body: some View {
        if let entry = model.inspector.inspected, let finding = model.inspector.spotlightFinding {
            let evidence = suggestions.spotlightEvidence(finding)
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                Text("Spotlight").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text(
                    "\(finding.spotlight?.observedFiles.formatted() ?? "Many") generated files. You may want to hide this folder from Spotlight."
                ).fixedSize(horizontal: false, vertical: true)
                if let decision = evidence.decision {
                    Text(decision.plainTitle).foregroundStyle(.secondary).help(evidence.reason)
                }
                HStack {
                    Button("Review…") { suggestions.reviewSpotlight(finding) }
                        .disabled(model.usingCachedResults || model.working || model.scanner.scanning)
                    if suggestions.spotlightHistory.reviews.contains(where: { $0.path == entry.path }) {
                        Button("Suggest Again") { suggestions.resetSpotlight(entry.path) }.disabled(model.working)
                    }
                }.controlSize(.small)
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
/// Guides the user through hiding a folder from Spotlight in System Settings, then records their own answer.
/// Dirlume can't verify Search Privacy, so "Done" saves a user confirmation, never a verified state.
struct SpotlightReviewView: View {
    var model: AppModel
    private var suggestions: SuggestionsModel { model.suggestions }
    var context: SpotlightReviewContext
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "magnifyingglass.circle.fill").font(.system(size: 40)).foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hide “\(context.entry.name)” from Spotlight?").font(.title3.bold())
                    Text(
                        "This folder has \(context.finding.spotlight?.observedFiles.formatted() ?? "many") generated files. Hiding it from Spotlight can make searches cleaner and indexing lighter. Your files aren’t changed."
                    ).fixedSize(horizontal: false, vertical: true)
                    Text(PathPresentation.abbreviated(context.entry.path)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(context.entry.path.display).textSelection(.enabled)
                }
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Text(
                        "In System Settings, open Spotlight, click Search Privacy, then add this folder with + or drag it into the list."
                    ).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open Spotlight Settings") { suggestions.openSpotlightSettings() }
                        Button("Copy Path") { copy(context.entry.path.display) }
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([context.entry.path.url])
                        }
                    }
                    Link("About Spotlight Search Privacy", destination: SpotlightSuggestions.instructionsURL)
                        .font(.caption)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            .help(SpotlightSuggestions.consequences)
            if suggestions.spotlightHistoryError != nil {
                Label("Your saved Spotlight choices couldn’t be read, so this choice can’t be saved.",
                    systemImage: "exclamationmark.triangle.fill"
                ).foregroundStyle(.orange).font(.callout)
            }
            HStack {
                Menu("Don’t Suggest Again") {
                    Button("Keep It Searchable") { suggestions.recordSpotlight(context, decision: .keepSearchable) }
                } primaryAction: {
                    suggestions.recordSpotlight(context, decision: .dismissed)
                }
                .fixedSize()
                .help("Stop suggesting this folder. The menu lets you record that you want it searchable.")
                .disabled(suggestions.spotlightHistoryError != nil)
                Spacer()
                Button("Close") { suggestions.pendingSpotlightReview = nil }.keyboardShortcut(.cancelAction)
                Button("Done — I Added It") { suggestions.recordSpotlight(context, decision: .excluded) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(suggestions.spotlightHistoryError != nil)
                    .help("Save that you added this folder to Search Privacy. Dirlume can’t check this itself.")
            }
        }
        .padding(20).frame(width: 560).fixedSize(horizontal: false, vertical: true)
        .disabled(model.usingCachedResults || model.working || model.scanner.scanning)
    }
}
