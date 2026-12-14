# Dirlume 1.0 delivery plan

The [production implementation and local acceptance evidence](implementation-status.md) are now present. Signed/provider/accessibility/full-app release gates remain explicit.

Implementation follows the specifications and evidence from selected spikes. All milestones below contribute to the same 1.0 release, including every ecosystem and application-cache recognition.

## Design decisions before implementation

The selected first wave, SP-001, SP-002 and SP-003, has [recorded findings](spikes/first-wave-results.md). Local access, filesystem and backup-interpretation contracts have been refined. The full charters remain inconclusive for explicitly named signing/provider/conformance/backend cases.

SP-004 through SP-008 also have [recorded results](spikes/investigation-results.md). Resolved contracts can guide implementation without waiting for unrelated matrix cases. Packaged-app history/helper validation, provider-sensitive behavior, production rule/native-restic conformance, staged-executor integration, complete-app scale and human/accessibility evidence retain their own gates.

UI validation uses app-internal instrumentation, owned-view snapshots and direct manual/participant tasks. Computer Use and global Accessibility/Screen Recording/Automation grants are not prerequisites for implementing or checking these slices.

The first production slice now has concrete constraints: bounded generation-scoped queries/materialized totals, raw-name/identity and fork-aware observations, qualified evidence presentation, and an explicit separation between analysis and staged actions. Correct the real-layout predicate misses before promoting rules into production compatibility claims.

Before implementing an affected subsystem, close its decision gate by recording findings, updating the normative contract and acceptance examples, and recording the chosen implementation in the decision log.

Other slices may progress when their behavior does not depend on an unresolved gate. For example, fixture formats and pure domain values can be developed while investigating access, but production backup-state labels should follow the evidence contract.

## Implementation slices

| Slice | Concrete deliverable | Entry decisions | Acceptance |
| --- | --- | --- | --- |
| M0 Evidence and contracts | Selected spike harnesses/results, refined specs, compatibility boundaries, decisions | Select bounded spikes from the backlog | Questions answered or narrowed with explicit next decisions |
| M1 Indexed explorer | macOS app/package scaffold, SQLite migrations, selected-root scanning, partial/error states, tree/table, largest files, filters and treemap | SP-001 access boundary, SP-002 metadata/identity, SP-006 scaling/rendering | AC-PLAT-001; AC-SCAN-001 through AC-SCAN-004; AC-PERF-001 |
| M2 Contextual classification | Versioned rule evaluation and complete ecosystem/application inventory with explanation inspector | SP-005 corpus and rule boundaries | AC-CLASS-001 through AC-CLASS-003 |
| M3 Backup audit and coverage | Time Machine, normalized restic import, policy evaluator, snapshot mappings, coverage explorer and protection requirements | SP-001, SP-003 and SP-008 | AC-TM-001/002; AC-RESTIC-001 through AC-RESTIC-003; AC-COV-001 through AC-COV-003 |
| M4 Duplicate analysis | Staged candidates, full-content evidence, metadata differences, inspection and retained-copy selection | SP-002 identity/cloud behavior and SP-007 content definition | AC-DUP-001 through AC-DUP-003 |
| M5 Recommendations and action plans | Explained recommendations, overlap handling, exact previews, Trash execution, Time Machine item changes and journal/recovery | SP-004 safety; relevant adapter/rule decisions | AC-REC-001; AC-ACT-001 through AC-ACT-004 |
| M6 Reports and configuration export | Markdown/JSON, redaction, exclusion-file generation and policy-effect preview | SP-003 literal pattern encoding and export schemas | AC-EXPORT-001/002; AC-PRIV-001 |
| M7 Release hardening | Accessibility, migration/interruption checks, signed/notarized delivery, compatibility manifests and complete evidence record | All material decisions resolved | All release gates in verification.md |

SP-006 may start with an isolated index/rendering prototype before M1; it does not need a production scanner. SP-008 can use a small interactive mockup after the backup evidence model is refined.

## First production slice

After the foundational decisions, implement one end-to-end vertical slice:

1. Select a folder and display scope/access information.
2. Collect metadata into a persistent scan generation with progress and errors.
3. Show sortable child entries and largest files.
4. Navigate the same aggregates through a treemap.
5. Cancel/reopen/rescan without misrepresenting completeness.

This slice validates shared index and presentation contracts before classification, hashing, and backup joins add load.

## Definition of done for a slice

- User-visible behavior and failure states have current requirement/acceptance coverage.
- Relevant spike findings are incorporated, with open questions linked rather than hidden in code.
- Meaningful automated checks and required signed/manual checks pass.
- Evidence, versions, uncertainty, cancellation, and privacy handling follow the domain model.
- Delivery does not depend on a deferred required 1.0 ecosystem or feature.

Calendar and staffing estimates should be revisited after the first wave, when access/helper work and restic compatibility have measured bounds.
