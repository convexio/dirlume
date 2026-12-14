# Dirlume design decisions

Accepted decisions capture the product baseline. Working design choices guide investigation but are not recorded as experimentally validated facts.

| Decision | Status | Record |
| --- | --- | --- |
| Minimum macOS 27.0, full 1.0 scope, spec-first delivery | Accepted | [Platform and scope](0001-platform-and-scope.md) |
| Swift 6, native macOS application | Working direction | [Architecture](../architecture.md) |
| Direct Developer ID distribution and access model | Working design | SP-001 |
| Effective query interpretation and user-level mutation boundaries | Accepted for observed semantics | [Time Machine evidence](0002-macos-access.md) |
| Need for a privileged read-only status helper | Open pending stable Developer ID/FDA test | [SP-001 results](../spikes/001-macos-access-results.md) |
| Local APFS byte measures, hard-link attribution and identity | Accepted within measured boundary | [Local APFS contracts](0003-filesystem-semantics.md) |
| Single native collector: bulk APFS, portable mode elsewhere | Accepted; portable mode unmeasured on non-APFS volumes | [0020](0020-single-collector.md) |
| Restic baseline and evaluator implementation | Open; regex-based native prototype rejected by broader conformance | [Restic compatibility](0004-restic-compatibility.md) |
| Production restic versions, import surface and backends | Open beyond measured corpus | [SP-003 results](../spikes/003-restic-fidelity-results.md) |
| Reversible capture, held recovery and live-writer limits | Accepted invariants; executor candidate | [Action safety](0005-action-safety.md) |
| Contextual evidence and conservative rule inventory | Accepted evidence boundaries; production conformance open | [Classification](0006-classification-rules.md) |
| SQLite/GRDB, bounded projections and materialized totals | Proposed from scale evidence; visible/full-app gates open | [Index scale](0007-index-scale.md) |
| Canonical logical fork content and metadata distinction | Accepted local contract; broader matrix open | [Duplicate content](0008-duplicate-content.md) |
| Qualified coverage presentation and study protocol | Proposed; human/accessibility validation open | [Coverage interpretation](0009-coverage-interpretation.md) |

## Recording a decision

Add a numbered decision record with context, evidence links, alternatives, chosen behavior, consequences, and affected requirements. Record proposed, accepted, rejected, or superseded status. Superseded records link to their replacements.

A spike result is evidence for a decision, not the decision itself. Incorporate the chosen behavior into the corresponding specification so implementers do not need to reconstruct the contract from experiment history.

- [0010 — Production implementation choices](0010-production-implementation.md): concrete package, index, matcher, UI, classification and staged-executor choices; bounded acceptance.
- [0011 — Native scan index](0011-native-scan-index.md): bulk APFS collector, compact synchronized snapshots, schema-1 migration and measured ncdu parity.

- [0012 — Evidence, recovery and scan lifecycle](0012-evidence-recovery-lifecycle.md): generation/configuration binding, complete-root protection, compact journals, provisional checkpoints, bounded paging and retention.
- [0013 — Spotlight exclusion suggestions](0013-spotlight-suggestions.md): contextual file-count ranking, manual Settings handoff, independent search/backup decisions and dated unverified user receipts.

- [0014 — Current scan workflow](0014-current-scan-workflow.md): startup refresh, read-only fallback, bounded retention, stable folder maps and progressive disclosure.

- [0015 — Cache discovery and external tool cleanup](0015-cache-discovery-and-tool-cleanup.md): exact conventional/environment roles, structural validation and bounded Homebrew preview with external command handoff.

- [0016 — Artifact signatures and mixed repository state](0016-artifact-signatures-and-mixed-state.md): pinned Python formats, typed artifact evidence, cache-scope expansion and separate cleanup eligibility.

- [0017 — Managed caches and inspection diagnostics](0017-managed-caches-and-inspection-diagnostics.md): uv/Playwright tool-maintenance roles, direct app Trash refusal and on-demand unresolved-evidence explanations.

- [0018 — Scan warnings, checkpoints and classification performance](0018-scan-warnings-checkpoints-and-classification-performance.md): usable completed scans with local warnings, cheaper/adaptive recovery saves, separate maintenance failures and profiled candidate evaluation.
- [0019 — Incremental recovery and file-backed observations](0019-incremental-recovery-and-file-backed-observations.md): append-only checksummed recovery frames, preallocated temporary observation storage, compact sorting keys and recycled reader mappings.
- [0020 — Single native collector](0020-single-collector.md): the C collector handles every new scan with bulk or portable `readdir`/`fstatat` enumeration; the Swift fallback is removed and more than 32 roots is refused.
