// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import Recommendations

/// Typed accessors for the string identifiers the Recommendations and Classification modules emit.
extension Recommendation {
    static let homebrewDownloadsRule = ClassificationEvidence.homebrewDownloadsRule

    var isToolMaintenance: Bool { kind == .toolMaintenance }
    var isSpotlightReview: Bool { kind == SpotlightSuggestions.kind }
    var isHomebrewDownloads: Bool { ruleIDs.contains(Self.homebrewDownloadsRule) }
    /// A recognized rebuildable or re-downloadable item that may go through the reviewed Trash flow.
    var isCleanupCandidate: Bool {
        kind == .review && !ruleIDs.isEmpty && risk != Self.protectedRisk
    }
    static let protectedRisk = "Protected"
}

extension ClassificationEvidence {
    static let homebrewDownloadsRule = "homebrew.downloads"
    var isHomebrewDownloads: Bool { id == Self.homebrewDownloadsRule }
}
