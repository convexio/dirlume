# Dirlume specification refinement spikes

All eight planned spikes have [recorded investigation results](investigation-results.md), local evidence and explicit remaining gates. Full-charter status remains inconclusive where production/platform/provider or human-study evidence is unavailable. Feasible first-wave continuations are recorded separately.

## Selected first wave

| ID | Question | Why it comes first | Proposed timebox |
| --- | --- | --- | --- |
| [SP-001](001-macos-access.md) | Which Time Machine/access capabilities work in a signed macOS 27 app, and is a helper necessary? | Determines distribution, permissions, status promises, and privilege boundary | 2 to 3 engineering days |
| [SP-002](002-filesystem-semantics.md) | What do sizes and file identities mean across APFS, links, packages, cloud placeholders, and mutations? | Determines scanner contracts, duplicate accounting and action preconditions | 2 to 3 engineering days |
| [SP-003](003-restic-fidelity.md) | Can imported policy and selected snapshot evidence be interpreted faithfully? | Determines supported imports, evaluator strategy, coverage semantics and export correctness | 2 to 3 engineering days |

These timeboxes exclude waiting for controlled hardware, test destinations, credentials, or participants. A timebox ends with an answer or a narrowed, actionable inconclusive result; it does not justify inventing a conclusion.

| Result | Status |
| --- | --- |
| [SP-001 observations](001-macos-access-results.md) | Local query/mutation semantics resolved; Developer ID/FDA/destination/helper matrix inconclusive |
| [SP-002 observations](002-filesystem-semantics-results.md) | Local APFS contracts resolved; provider/compression/snapshot/other-filesystem matrix inconclusive |
| [SP-003 observations](003-restic-fidelity-results.md) | Bounded local policy and matching findings resolved; production conformance/version/backend matrix inconclusive |

Subsequent [filesystem metadata](first-wave-continuations.md) and [matcher conformance](restic-conformance-continuation.md) continuations add measured cases. The latter found concrete native semantic failures and invalidates any production inference from the original 142 matching examples.

## Selected remaining investigations

| ID | Question | Dependency | Proposed timebox |
| --- | --- | --- | --- |
| [SP-004](004-action-safety.md) | How strong can preview-to-execution validation and Trash recovery be on a live filesystem? | SP-002 identity and scope semantics | 2 days |
| [SP-005](005-classification.md) | Which contextual rules distinguish artifacts/caches from state reliably? | Stable classification evidence model | 2 to 3 days |
| [SP-006](006-index-scale.md) | Which index/query/rendering design meets the large-tree budgets? | SP-002 observation contract; synthetic data may start earlier | 2 days |
| [SP-007](007-duplicate-content.md) | What is an exact duplicate on macOS, and which metadata differences constrain cleanup? | SP-002 filesystem/cloud semantics | 1 to 2 days |
| [SP-008](008-coverage-interpretation.md) | Do people correctly interpret policy, snapshot presence, freshness, and independence? | SP-003 evidence vocabulary | 1 to 2 days plus participant scheduling |

## SP-005 contextual rule validity

Question: which evidence supports actionable recognition across every required ecosystem and a named initial application inventory?

Experiments: assemble positive, misleading-name, nested-workspace, custom-location, locally modified, offline-regeneration, and application-state fixtures. Evaluate a small declarative predicate prototype rather than building the full engine. Include every ecosystem and nominate concrete framework/macOS/third-party cache rules.

Required outputs: versioned initial rule inventory, application list, bounded manifest predicates, confidence/disqualifier examples, false-positive/missed-candidate report, and action eligibility boundaries.

Decision: fix the initial rule schema and 1.0 corpus. Update classification-rules.md, R-CLASS-001 through R-CLASS-004, AC-CLASS-001 through AC-CLASS-003, and recommendation risk handling. High-confidence cleanup false positives must be resolved or downgraded before a rule is actionable.

## SP-006 index and explorer scale

Question: can the proposed SQLite/GRDB index and native rendering keep memory bounded and navigation responsive?

Experiments: generate 1 million and 5 million entry datasets with wide/deep directories, long/Unicode names, overlapping roots and mixed evidence. Compare parent queries, aggregation strategies, pagination, and treemap node limits. Prototype SwiftUI versus AppKit for representative large views. Measure concurrent ingest, filtering, selection and cancellation.

Required outputs: reproducible corpus, query plans, RSS/database/latency measurements, rendering/accessibility behavior, chosen indexes and invalidation strategy, and accepted or revised performance budgets.

Decision: choose persistence and view implementations from the measurements. Update architecture.md, domain-model.md, AC-PERF-001 and the budgets in verification.md. A beautiful small-tree demo does not resolve this spike.

## SP-007 exact duplicate content

Question: what must be equal for Dirlume to call files exact content duplicates, and what additional differences require review?

Experiments: compare data forks, resource forks, empty forks, xattrs, ACLs, Finder tags, ownership, hard links, clones, sparse/compressed representations, concurrent mutations and online-only items. Test a canonical streamed hashing envelope and pre/post-read metadata checks.

Required outputs: content-definition version and digest encoding, supported file types, metadata comparison policy, hash-cache invalidation rules, I/O/memory observations, and fixtures that distinguish a content match from safe interchangeability.

Decision: fix duplicate-group membership and action eligibility. Update domain-model.md, actions-and-safety.md, R-DUP-001 through R-DUP-003, and AC-DUP-001 through AC-DUP-003. Hashing must not implicitly hydrate cloud placeholders.

## SP-008 coverage interpretation

Question: can users distinguish policy eligibility, historical presence, freshness, and independent copies, and choose the right next action?

Experiments: use an interactive mockup with eligible/no-evidence, excluded/historical-copy, stale/current-metadata, same-volume-copy, unknown/offline, and mixed-directory scenarios. Ask representative users to explain each state and choose a next step; do not teach the labels immediately before the task.

Required outputs: observed interpretations/misunderstandings, revised labels and explanations, important-root/freshness setup defaults, accessible non-color presentation, and measurable acceptance tasks.

Decision: fix presentation vocabulary and protection setup behavior. Update product-spec.md, backup-auditing.md, domain-model.md, R-COV-001 through R-COV-003, and AC-COV-003. A misunderstanding that unknown means protected requires a design change.

## Conduct and completion

Use disposable local roots and isolated backup repositories/destinations. Treat permission changes and real cloud/destination access as controlled test setup; record and restore test configuration. Keep personal paths and credentials out of committed evidence.

Put retained experimental harnesses/fixtures under a dedicated spike directory when selected. Keep production targets independent until the findings justify integration.

Record results alongside the charter using the [result template](result-template.md). Each result must link concrete specification edits, acceptance examples and a decision. Do not mark a spike answered merely because commands ran successfully.

Statuses are proposed, selected, running, answered, and inconclusive. Only evidence-backed results change answered status. Inconclusive results identify the missing condition and the smallest next experiment or product decision.
