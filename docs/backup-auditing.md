# Backup policy and coverage auditing

Dirlume evaluates what a backup definition intends to include and separately records what a relevant snapshot contains. Current policy, historical presence, freshness, current-file comparison, and destination independence remain distinct.

Requirements are R-TM-001 through R-COV-003 in the [product specification](product-spec.md). The initial adapter contracts are refined by SP-001 and SP-003.

## Evidence contract

Every observation records its adapter/version, collection time, definition version, inspected scope, completeness, and reason. Snapshot evidence additionally identifies the snapshot and source mapping.

Policy states are:

- **Eligible:** a complete supported policy evaluation permits the item.
- **Excluded:** a supported policy rule excludes the item, with origin evidence.
- **Outside scope:** the item is not among the definition's sources.
- **Unknown:** access, configuration, semantics, or mapping prevents an answer.

The UI may use Included as a policy label only when it explains that this means eligible under the configured policy. It must not imply completed backup presence.

Snapshot-confirmed means the path was observed in an identified snapshot. Snapshot evidence does not prove the current bytes match, the repository is healthy, or a restore will succeed. A metadata match is presented as a metadata comparison.

Absence is established only after a relevant, complete listing and an unambiguous source mapping. Errors, missing credentials, an offline destination, or a partial listing produce unknown evidence.

A complete listing describes the snapshot, not the success of the original backup run. A source-read failure can still produce a restic snapshot whose later metadata queries succeed. Record backup-run outcome separately and leave it unknown without attributable run evidence. Per-file presence remains useful, while absence alone must not be attributed to an exclusion or a successful source traversal.

## Time Machine adapter

The working implementation uses supported system interfaces:

| Concern | Candidate interface | Required interpretation |
| --- | --- | --- |
| Effective exclusion | CSBackupIsItemExcluded | Effective result can include ancestors; a negative answer needs successful existence/access preflight |
| Backup exclusion metadata | Foundation resource properties | Supporting effective evidence; an inherited result does not establish an item's own exclusion |
| Configured destinations | Structured tmutil destinationinfo output | A configured destination need not be mounted or reachable |
| Basic status/history | Documented tmutil queries verified on macOS 27 | Unavailable, privilege-limited, and absent-history results differ |
| Supported item changes | Native item-exclusion API or tmutil adapter | Re-read effective state after applying a reviewed change |

Apple documents the effective query's ancestor behavior and the different privilege implications of item and fixed-path changes. The installed tmutil manual is also part of the compatibility evidence. [Primary references](sources.md)

The native Boolean query, Foundation property, and tmutil isexcluded can return a negative answer for nonexistent or inaccessible paths without an informative failure. Before treating a negative answer as eligible, establish that the target exists and the relevant metadata/ancestor access succeeded. Otherwise preserve unknown with the preflight error. A successful command exit alone is insufficient.

Do not infer that a child has its own exclusion merely because both child and parent are effectively excluded. Foundation's exclusion property can itself reflect inherited exclusion. Report the nearest established ancestor cause where possible and preserve unresolved origin otherwise; the property alone does not prove a removable local exclusion.

Removing an item exclusion may leave an ancestor/system/path exclusion active, even when the mutation API reports success. Record mutation acceptance separately from observed effective post-state. Inclusion previews must explain this and must not change a broader ancestor without displaying all affected descendants.

Basic status includes configured destinations, available/unavailable status observations, and last completed backup information when obtainable. Queries need bounded execution; timeout is its own unknown reason and must not be relabeled as a demonstrated privilege denial. The exact supported fields, access prerequisites, and helper decision are SP-001 outputs. Persistent inability to obtain required fields in the supported configuration must trigger a design decision, not silent replacement with an always-unknown field.

Time Machine per-file snapshot inspection is an optional evidence source within 1.0, subject to supported APIs and access. When unavailable, its policy audit remains useful and its per-file snapshot evidence remains unknown. Local snapshots on the source storage must be distinguished from independent destination copies.

## Restic definition import

The required initial formats are:

| Input | Contract |
| --- | --- |
| Guided definition form | Explicit sources, repository reference, working directory, policy, and relevant context |
| Dirlume JSON | Versioned normalized definition with credential references and provenance |
| Exclusion files | Imported as policy inputs with their path and evaluation context |
| Single command | Restricted tokenization of one restic invocation, with no evaluation or execution |

Wrapper-format imports, including resticprofile and autorestic, remain explicit open candidates. SP-003 must record whether either is required for the initial user workflows before freezing importer scope.

Command import must reject or leave unresolved shell control flow, command substitution, pipelines, hooks, and dynamic values. Tilde, glob and brace source expansion, unquoted comment syntax and unquoted shell operators must not be assumed resolved after tokenization; preserve sufficient quoting provenance or conservatively reject ambiguous command input and direct it to the explicit form/JSON path. Relative sources need an explicit original working directory. Expansions require explicit bound values; the app's own environment must not silently replace the original job's environment. Keep the original input's sensitive values redacted in diagnostics.

The normalized model includes sources and source-list mode, working directory, resolved policy inputs, filesystem/cloud options, host/tag selectors, destination identity, supported semantics version, and unresolved fields.

Support analysis without repository credentials. Repository inspection is a separate explicit connection using a selected restic executable and controlled environment. Imported password commands or executable backend overrides must not run automatically.

## Restic policy compatibility

A versioned compatibility declaration must enumerate supported restic versions, import forms, policy options, source-list modes, and backends. Unknown policy-affecting flags invalidate the affected evaluation rather than being ignored.

SP-003 must establish parity for pattern matching, case-insensitive variants, ordered negation, explicit-source behavior, environment expansion, cache/marker exclusions, file-size limits, filesystem boundaries, source lists, and cloud-file handling. Use the official implementation/tests and isolated repository comparisons as the oracle. [Restic policy references](sources.md)

The evaluator implementation remains open. SP-003's 142 native static examples demonstrated feasibility, while the broader pinned Go comparison exposed semantic mismatches in character classes, Unicode case handling and error results. The current Foundation-regex prototype must not evaluate production policy. A faithful native parser/matcher or a bounded pinned helper must pass the retained counterexamples and full declared compatibility corpus. Python policy parity is separate from native end-to-end conformance. Any adapted source/tests retain their applicable notices.

Matching and validation need explicit work/cancellation budgets. Budget exhaustion or unsupported syntax produces unknown, not notExcluded. The continuation found process-budget inconclusives in both engines, so selecting a Go-derived implementation alone is not a complexity guarantee.

Record the oracle/compiler/Unicode boundary as well as the restic source version for case-sensitive/insensitive conformance. The expanded oracle used Go 1.27.1, while the installed repository oracle binary used Go 1.26.5; do not silently generalize runtime-sensitive results across that boundary.

An exclusion-file export must be evaluated using the same semantics as the imported definition. It must not borrow Git ignore or Foundation glob behavior.

Preserve case-sensitive and case-insensitive pattern groups and their origins. In the measured restic baseline, file-supplied patterns append after CLI patterns independent of argv position, and negation cannot cancel an exclusion in the other case-sensitivity group. Literal export must handle environment expansion and whitespace trimming: double dollar signs and use tested literal whitespace encoding where representable; reject line-delimited paths that cannot round-trip.

The [mounted-boundary continuation](spikes/first-wave-continuations.md) verifies --one-file-system against an actual distinct mounted device: evaluate the starting filesystem separately for every explicit source. A nested mount is excluded under its ancestor source but is included when explicitly supplied as another source. That traversal boundary is not evidence of independent physical backup storage.

## Snapshot inspection and mapping

Use structured snapshot metadata and streamed node listings from supported restic versions. Tolerate unknown non-semantic fields, handle known/unknown message types explicitly, drain stderr, and treat failed commands or truncated output as incomplete evidence. Transport completion must be supplied separately to the parser: a valid JSON prefix ending at a record boundary is not proof that the whole listing was captured.

Semantic completeness additionally requires a validated header matching the selected snapshot identity, required node fields/types, and the declared source/listing scope. Syntactically valid JSON with a missing identity or malformed node cannot authorize negative evidence.

Before joining snapshot paths to local entries:

1. Select the repository and relevant host/source/tag cohort.
2. Choose a completed snapshot according to an explicit selection policy.
3. Establish source-root and any mount/path remapping.
4. Bind selection/mapping to the current definition and mapping revisions, and record exact listing scope and recursive traversal.
5. Compare local observations with mapped snapshot entries.

Do not use the repository's globally latest snapshot as a default match for every definition. Renamed volumes and historical path changes need an explicit mapping or an unknown result.

Compare snapshot times as timezone-aware instants, not lexicographically ordered timestamp strings. Different valid RFC3339 offsets can reverse textual order; missing/invalid time-zone information makes time-based selection unresolved.

A directory-filtered nonrecursive listing cannot establish absence among deeper descendants. Only the explicitly listed scope can produce negative evidence. An explicitly supplied file source can remain included despite a matching exclusion; its preview must propose a source-definition change rather than promise that a new exclusion pattern will remove it from future input.

SP-003 must fix the JSON schemas, snapshot selection rules, partial-backup treatment, and initial supported restic version range. Successful node listing alone is not original backup-run success, repository integrity, or restore verification. [Restic JSON references](sources.md)

## Protection requirements

Users identify important roots and review requirements for ongoing policy coverage, freshness, acceptable destinations, and independent copies. Suggested roots/defaults must be visible and editable; a scanner must not claim to discover all important data automatically.

Known source/destination storage relationships are evidence about independence. A destination on the source volume is not an independent copy. A remote location can have unresolved independence characteristics. Cloud synchronization and a source-control remote do not establish backup evidence.

Count known independent failure domains, not repository definitions. Multiple repositories on the same physical storage do not satisfy multiple independent copies, and different volume UUIDs alone do not prove separate physical devices. Independence needs recorded discovery/attestation provenance; unresolved topology remains unknown.

Reachability now is separate from historical evidence: an unplugged destination does not erase a previously observed, still-fresh copy with current matching metadata. Conversely, offline without established presence is unknown. Future snapshot timestamps require clock/provenance review rather than automatically passing freshness.

The default assessment is ongoing protection. A qualifying copy needs current policy eligibility, relevant sufficiently fresh snapshot presence, a suitable independent destination, and a current-file comparison without known newer/different local state. A metadata match is still described as metadata evidence. Unknown comparison, mapping, access, or independence cannot establish a qualifying copy.

Assessment rules:

- Report meetsConfiguredEvidence only when the specified number of suitable, sufficiently fresh independent snapshot observations is established for the assessed scope.
- Report gap when evidence establishes that a requirement is unmet.
- Report unknown when unresolved evidence could change that conclusion.
- Report notAssessed when the requirement or scope has not been evaluated.

An old snapshot can coexist with a present-day policy exclusion. Historical presence must not suppress a recommendation to review future coverage, and a recent snapshot must not hide known newer local changes. Directory summaries must expose mixed child states and unassessed/inaccessible counts; they cannot qualify an entire root from a sampled subset.

## Exported backup changes

Time Machine plans identify the exclusion kind, exact target, ancestor effects, required access, and expected effective post-state.

Restic plans generate a separate exclusion file plus adoption instructions and a previewed affected set. The export must report literal-path encoding problems, unresolved environments, and policy interactions. It must not silently rewrite scripts or wrapper configurations.

Adding exclusions can reduce future backup input. It does not establish immediate repository savings or remove historical snapshots.
