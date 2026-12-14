# First investigation wave findings

SP-001, SP-002 and SP-003 produced runnable experimental harnesses, sanitized observations, and concrete specification changes. Their full charters remain inconclusive where the required platform, provider, transport or compatibility matrix could not be established. The local findings below are usable design evidence.

## Results and decisions

| Investigation | Measured boundary | Result and decision |
| --- | --- | --- |
| SP-001 macOS access | Native exclusions and item mutations in CLI, direct packaged and LaunchServices ad-hoc contexts | [Results](001-macos-access-results.md), [access interpretation decision](../decisions/0002-macos-access.md) |
| SP-002 filesystem semantics | Local APFS fixtures, isolated remount, fork measures, cached metadata and a warm metadata benchmark | [Results](002-filesystem-semantics-results.md), [local APFS decision](../decisions/0003-filesystem-semantics.md) |
| SP-003 restic fidelity | Version-pinned local repositories, policy/import/export/listing controls and native static matcher examples | [Results](003-restic-fidelity-results.md), [compatibility direction](../decisions/0004-restic-compatibility.md) |

## Adopted contract changes

1. **A negative exclusion answer needs valid access evidence.** Native/Foundation and tmutil queries can report not excluded for nonexistent or inaccessible paths. Preserve the raw answer, access/existence observations and interpreted policy separately.
2. **Exclusion origin and mutation result are separate from effective state.** Foundation's property can inherit ancestor exclusion, and clearing a child's exclusion can succeed while the parent still excludes it.
3. **Revalidation must read fresh metadata.** A cached URL retained old size/timestamps and even old-path metadata after rename. Opaque Foundation identifiers also changed across a controlled remount; persisted observations need fresh binding.
4. **Size measures need explicit definitions.** Resource-fork content distinguishes total and data-fork measures. Reported allocation is not exclusive storage, and Foundation/native fallback equivalence must not be assumed for unmeasured metadata cases.
5. **Path and object totals are different projections.** Deduplicate overlapping paths before hard-link objects; use explained deterministic attribution for an additive unique-object treemap. Clones remain distinct objects.
6. **Restic policy normalization must preserve structure.** Pattern groups, file-after-CLI ordering, source-list modes, execution context and explicit-source immunity affect results beyond glob matching.
7. **Snapshot listing is not backup-run success.** A partial backup can create a snapshot whose later listings succeed. Preserve listing transport/semantic completeness and original run outcome independently.
8. **Negative evidence needs a validated scope.** Validate selected snapshot identity, node schema, source/mapping revisions, recursive listing scope and lossless transport. Compare timestamp instants across offsets; a valid JSON prefix or a wrong cohort cannot establish absence.
9. **Imports and exports need exact semantics.** Unresolved shell source expansion/working directory cannot become coverage; literal exclusion targets must round-trip or be rejected, including no-op exclusions for explicit file sources.

## Implementation direction

Continue with an unprivileged core, a bulk-first local APFS scanner candidate with bounded fallback/enrichment, and a versioned native Swift restic evaluator candidate. Keep complete parser correctness, end-to-end evaluator parity and scale acceptance as implementation gates. Experimental harness code is reference evidence, not a production module.

Subsequent [conformance continuation](restic-conformance-continuation.md) exposed mismatches in the regex-based Swift candidate. Its original static-example success does not justify production use; the updated architecture keeps a faithful native implementation versus a bounded helper open.

The helper decision stays open until a stable Developer ID application with controlled Full Disk Access and an isolated destination establishes whether elevated queries are necessary. Successful terminal queries do not substitute for that packaged-app test.

## Remaining experiments

| Area | Smallest useful continuation | Delivery consequence |
| --- | --- | --- |
| Packaged macOS access | Stable Developer ID LaunchServices probe with deliberate FDA grant/revocation and isolated destination | Resolves history/helper and permission-lifecycle gates |
| Provider and filesystem semantics | Controlled online-only files, actual mount boundaries/triggers, additional compression storage forms, permitted isolated snapshot | SP-007 verified inline-zlib compression; other traversal/allocation cases remain open |
| Native restic conformance | Integrate policy traversal/options with Swift and run malformed-pattern, Unicode, complexity and expanded upstream corpus tests | Required before declaring production evaluator compatibility |
| Real backup definitions/backends | Select sanitized representative definitions and a transport profile | Resolves wrapper demand, executable settings and backend support |
| Action execution | SP-004 using the new fresh-metadata, remount, inherited-policy and retained-copy counterexamples | Refines preview-to-mutation and crash recovery limits |
| Large index and explorer | SP-006 with complete metadata and million-entry datasets | Determines database/rendering choices and accepted resource budgets |

Each continuation retains its own evidence and updates the affected specification. The complete 1.0 scope and macOS 27.0 minimum remain unchanged.
