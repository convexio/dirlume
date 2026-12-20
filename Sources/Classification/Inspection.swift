// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Foundation

/// Why an inspected location was not (fully) recognized. Raw values are the JSON wire format.
public enum DiagnosticCode: String, Codable, Sendable {
    case notDirectory = "not_directory"
    case cloudScope = "cloud_scope"
    case metadataUnavailable = "metadata_unavailable"
    case noMatchingRole = "no_matching_role"
    case cacheBindingMissing = "cache_binding_missing"
    case projectContextIncomplete = "project_context_incomplete"
    case projectContextMissing = "project_context_missing"
    case projectContextMismatch = "project_context_mismatch"
    case producerDependencyMissing = "producer_dependency_missing"
    case structureUnconfirmed = "structure_unconfirmed"
    case managedSignatureUnconfirmed = "managed_signature_unconfirmed"
    case integrityUnconfirmed = "integrity_unconfirmed"
    case storeFormatUnconfirmed = "store_format_unconfirmed"
    case inspectionBudgetReached = "inspection_budget_reached"
    case projectRoleMismatch = "project_role_mismatch"
    case cacheRoleUnconfirmed = "cache_role_unconfirmed"
}

public struct ClassificationDiagnostic: Codable, Sendable, Identifiable {
    public var code: DiagnosticCode
    public var ruleID: String?
    public var message: String
    public var id: String { code.rawValue + ":" + (ruleID ?? "") }
}

public struct ClassificationInspection: Codable, Sendable {
    public var classifications: [ClassificationEvidence]
    public var diagnostics: [ClassificationDiagnostic]
}
