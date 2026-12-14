# Investigation results and implementation decisions

All eight planned spikes have reproducible local artifacts and result records. The findings refine the 1.0 specification without treating untested platform matrices, human comprehension or component benchmarks as complete product acceptance.

## Evidence inventory

| Spike | Local evidence | Result |
| --- | --- | --- |
| SP-001 macOS access | 82 query/mutation/redaction controls across three launch modes | [Access findings](001-macos-access-results.md) |
| SP-002 filesystem semantics | 65 fork/cache/identity/accounting controls plus continuation fixtures | [Filesystem findings](002-filesystem-semantics-results.md) |
| SP-003 restic fidelity | 92 local oracle controls, 142 native matching examples plus mounted-boundary continuation | [Restic findings](003-restic-fidelity-results.md) |
| SP-004 action safety | 135 controls, native Trash, staged capture, five SIGKILL windows and owned-volume tests | [Action findings](004-action-safety-results.md) |
| SP-005 classification | 162 synthetic checks over 153 cases/37 rules; 13 real-layout observations with 7 matches, 5 preserved misses and 1 unavailable artifact | [Classification findings](005-classification-results.md) |
| SP-006 index scale | 1m/5m generated rows, 60 integrity controls, pinned GRDB and offscreen native views | [Scale findings](006-index-scale-results.md) |
| SP-007 exact content | 42 fork/framing/metadata/mutation/growth/cancellation controls and verified inline compression | [Duplicate findings](007-duplicate-content-results.md) |
| SP-008 interpretation | 446 semantic controls, eleven-scenario native app, two owned-view renders and study protocol; zero human participants | [Coverage study findings](008-coverage-interpretation-results.md) |

The [filesystem continuation](first-wave-continuations.md) adds 62 controls on case-sensitive APFS/HFS+, raw names/capabilities and actual restic mounted-device traversal. All owned images were detached and removed. ExFAT image creation failed and supplies no ExFAT behavior evidence.

The [restic conformance continuation](restic-conformance-continuation.md) compares 788 bounded cases with official pinned Go filter code: 683 agreed, 98 had semantic disagreements and seven exceeded process budgets. All prior 142 examples still agree. This rejects the regex-based native prototype for production; the generated corpus is not a production accuracy estimate. The oracle uses Go 1.27.1/Unicode 17.0.0, distinct from the installed binary's Go 1.26.5 runtime.

## Decisions now supported

- Guard negative Time Machine answers with access/existence evidence and re-read effective post-policy.
- Retain raw filesystem names and volume-scoped capabilities, fork measures, fresh identity binding and explicit hard-link attribution.
- Use reversible same-volume capture with verification after capture, held-review states, exclusive rollback and phase-aware reconciliation. Preflight-only Trash is insufficient; staging does not freeze writers.
- Separate owner confidence, modification/regeneration evidence and action risk. Preserve actual rule misses rather than extrapolating synthetic accuracy.
- Use bounded keyset projections, coherent generations, materialized aggregates and bounded caches. Keep AppKit/SwiftUI selection and full-app budgets open until visible tasks are measured.
- Use a versioned logical data/resource-fork digest and keep metadata compatibility separate. Growth/cancellation must not publish incomplete hashes.
- Preserve restic grouping, explicit-source semantics, recursive verified scope, transport/semantic completeness and original run outcome separately.
- Reject the current regex-based Swift restic prototype for production: broader pinned conformance exposed semantic mismatches despite its static-example pass. Faithful native semantics versus a bounded helper remains a decision.
- Count independent failure domains, preserve valid offline historical evidence and expose current-file/restore uncertainty in qualified coverage wording.

The [decision index](../decisions/README.md) records accepted local invariants separately from proposed implementations and open compatibility declarations.

## Remaining gates

| Gate | Required continuation |
| --- | --- |
| Stable production signing/access | Developer ID identity, controlled Full Disk Access grant/revocation, isolated Time Machine destination and packaged-app lifecycle |
| Provider and storage matrix | Controlled online-only provider fixtures, more compression types, permitted isolated snapshot, ExFAT/other filesystem behavior and transport profiles |
| Classification conformance | Bounded native predicates corrected against the five real-layout misses, actual fresh application profiles, trustworthy version/modification/regeneration evidence |
| Production content/actions | Integrate full fork/metadata validation, staged executor, durability/fault handling and provider-specific recovery |
| Full-app scale and accessibility | Complete schema/ingest/hash/audit/UI mixed load, visible scrolling/selection/resize, input-to-display and VoiceOver |
| Human interpretation | Direct participant/manual native study; model/rendering checks are not usability results, and Computer Use grants are not required |
| Native restic production parity | Full traversal/options, malformed/Unicode/complexity conformance, supported-version/backend declaration |

These gates preserve the complete 1.0 scope. They distinguish what implementation can now rely on from what still needs evidence; an unknown placeholder does not fulfill an unimplemented release requirement.
