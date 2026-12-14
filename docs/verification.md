# Dirlume verification and acceptance

Acceptance scenarios connect the 1.0 requirements to observable outcomes. Spikes refine ambiguous contracts before production implementation. Tests should target meaningful semantics, failure handling, and unsafe outcomes.

## Traceability

| Requirement group | Acceptance scenarios | Primary design gate |
| --- | --- | --- |
| R-PLAT-001 through R-PLAT-003 | AC-PLAT-001, AC-PRIV-001 | Platform decision and SP-001 |
| R-SCAN-001 through R-SCAN-005 | AC-SCAN-001 through AC-SCAN-004, AC-PERF-001 | SP-002, SP-006 |
| R-CLASS-001 through R-CLASS-004 | AC-CLASS-001 through AC-CLASS-003 | SP-005 |
| R-DUP-001 through R-DUP-003 | AC-DUP-001 through AC-DUP-003 | SP-002, SP-007, SP-004 |
| R-TM-001 through R-TM-002 | AC-TM-001, AC-TM-002 | SP-001 |
| R-RESTIC-001 through R-RESTIC-003 | AC-RESTIC-001 through AC-RESTIC-003 | SP-003 |
| R-COV-001 through R-COV-003 | AC-COV-001 through AC-COV-003 | SP-003, SP-008 |
| R-REC-001 through R-REC-002 | AC-REC-001, AC-ACT-001 | SP-005, SP-004 |
| R-ACT-001 through R-ACT-004 | AC-ACT-001 through AC-ACT-004 | SP-004, SP-001, SP-003 |
| R-EXPORT-001 through R-EXPORT-003 | AC-EXPORT-001, AC-EXPORT-002 | SP-003, SP-004 |
| R-UX-001 through R-UX-002 | AC-UX-001, AC-COV-003 | SP-006, SP-008 |
| R-PRIV-001 through R-PRIV-002 | AC-PRIV-001, AC-SCAN-004, AC-RESTIC-002 | SP-001, SP-003, SP-007 |

## Acceptance scenarios

| ID | Scenario | Required outcome |
| --- | --- | --- |
| AC-PLAT-001 | Install a signed/notarized build on macOS 27.0 and a supported newer patch | App launches; all shipped targets declare the 27.0 minimum; all required ecosystem families are present |
| AC-SCAN-001 | Scan ordinary/fork/sparse/compressed/link/overlap fixtures on supported volumes, including measured APFS/HFS+ name/capability differences | Total/data-fork measures and raw names remain distinct; unknown capabilities remain unknown; unique accounting follows the volume contract |
| AC-SCAN-002 | Navigate/filter/sort the same scan through treemap, table, breadcrumbs and largest-file search | Scope and selection stay synchronized; byte measure and partial totals are clear |
| AC-SCAN-003 | Deny access, remove a volume, mutate a directory, cancel a scan, and relaunch mid-scan | Successful observations remain available; missing/partial/stale scopes remain explicit |
| AC-SCAN-004 | Scan links, mount triggers, packages and online-only file-provider items | Default scope is respected; no implicit cloud download or unexpected mount/traversal occurs |
| AC-CLASS-001 | Evaluate required ecosystems against both synthetic and pinned real generated artifacts, including npm cache, Python bytecode and Gradle outputs | Rule claims distinguish measured layouts from hypotheses; real misses remain visible; bounded version-aware predicates have evidence, explanation and regeneration conditions |
| AC-CLASS-002 | Put artifact-like names outside projects, mix nested contexts and introduce local modifications | Misleading names do not produce high-confidence cleanup; ambiguity requires review |
| AC-CLASS-003 | Evaluate the named macOS/third-party application corpus beside profiles and stateful directories | Only established cache subtrees qualify; state/user content is preserved |
| AC-DUP-001 | Analyze equal-size different files, staged-fingerprint collisions, identical content and hard links | Full-content evidence determines groups; hard links do not count as redundant physical copies |
| AC-DUP-002 | Analyze equal data forks with different resource forks, ACLs/tags/xattrs, and cloud placeholders | Content definition is honored; metadata differences and skipped cloud content are explicit |
| AC-DUP-003 | Change/remove a retained or selected duplicate after review | Execution rejects the invalid precondition; no unattended replacement copy is chosen |
| AC-TM-001 | Audit direct item, ancestor, fixed-path, volume, nonexistent and inaccessible exclusions in disposable fixtures | Negative native/tmutil answers do not override failed access/existence preflight; inherited resource properties do not prove a local exclusion; child inclusion does not silently remove a parent exclusion |
| AC-TM-002 | Audit configured/unconfigured/offline destinations with relevant access granted and denied, including hanging queries | Basic status works in the supported configuration; denial, timeout, unavailable history and no history are distinguishable |
| AC-RESTIC-001 | Compare supported policy evaluation against reference snapshots and pinned malformed/Unicode/generated/complexity cases | Results and errors agree; mismatches block declared support; budget exhaustion remains unknown; the known nonconformant regex prototype cannot be promoted |
| AC-RESTIC-002 | Import dynamic shell constructs, unquoted comments/operators, unresolved tilde/glob/brace sources or relative-source working directories, unknown policy flags, hooks, password commands and unresolved environment values | Nothing is executed; quoted literal syntax remains distinct; affected evaluation is unknown with a specific unresolved input |
| AC-RESTIC-003 | Inspect multiple hosts/tags/roots, differing timestamp offsets, remapped paths, stale snapshots, a backup exiting 3 that creates a snapshot, truncated JSON at valid record boundaries, and malformed/mismatched headers or nodes | Selection compares valid instants in the relevant cohort; transport/semantic completeness and backup-run outcome remain separate; incomplete/unmatched listings never become absence |
| AC-COV-001 | Show eligible files without snapshot evidence and excluded files present historically | Independent policy/evidence indicators preserve both facts |
| AC-COV-002 | Assess important roots with stale/future evidence, current exclusions, newer local changes, same-storage copies, repeated failure domains, offline-known/unknown copies and partial scans | Requirements count established independent domains; reachability does not erase valid history; uncertainty/partial scope cannot become a whole-root meet |
| AC-COV-003 | Ask users to interpret eligible, snapshot-confirmed, stale and unknown states | Users can distinguish policy from historical presence and identify the next useful action |
| AC-REC-001 | Combine large artifact, backup-gap, inclusion and ambiguous-state findings | Each recommendation has evidence, confidence, risk and consequences; unknown data is not declared disposable |
| AC-ACT-001 | Select overlapping directories, rule findings and duplicate groups | Preview contains exact capture/final operations, recovery/held effects, descendants, retained copies and deduplicated estimates |
| AC-ACT-002 | Replace targets/ancestors before or after preflight, remount/reuse a path, change descendants, or write through an open descriptor/hard link after staging | Fresh anchored checks refuse stale inputs; unexpected captured objects do not advance to final Trash under the staging assumptions; temporary movement and residual live-writer limits are explicit |
| AC-ACT-003 | Cancel/crash before/after capture or Trash, lose the result journal, and restore to an occupied path | Phase-aware reconciliation never blindly replays; exclusive restore preserves collisions; held/unknown outcomes persist; optional bookmarks require fresh validation |
| AC-ACT-004 | Change an item exclusion while an inherited exclusion remains, and export restic changes | Effective post-state is shown; exported changes remain unadopted until reassessed |
| AC-EXPORT-001 | Export Markdown/JSON with path redaction, mixed evidence and credentials in source inputs | Schemas, dates, versions, uncertainty and redaction remain correct; credentials do not leak |
| AC-EXPORT-002 | Export exclusion targets containing pattern characters, spaces, Unicode, dollar signs and line breaks | Literal intent is preserved or export rejects the target; matched set agrees with the preview |
| AC-UX-001 | Complete main journeys with keyboard/VoiceOver and without interpreting color | Table and inspector expose all essential actions and evidence; focus and progress are usable |
| AC-PRIV-001 | Run local analysis offline, inspect persistence/logs, revoke access and reconnect a repository | Local analysis remains available; secrets are excluded from index/logs/exports; access changes are honored |
| AC-PERF-001 | Scan and explore the large representative corpus with hashing and audit work active | Measured resource/query/render budgets hold under the recorded reference conditions |

## Native UI validation method

Spotlight-specific checks cover contextual eligibility, finalized file-count ordering, independent backup/search decisions, identity/boot-bound manual receipts, reviewed filtering/reset, malformed-history preservation and redacted/backward-compatible reports. Own-view flags `--spotlight-preview`, `--spotlight-inspector-preview` and `--spotlight-review-preview` use a visible disposable generated-tree fixture. They never open System Settings. `scripts/probe-spotlight.py` samples read-only query visibility; zero matches remain unknown even when volume indexing is enabled. Manually validate the Settings link/fallback, adding/removing an owned folder and user understanding of confirmation versus verified policy. See [decision 0013](decisions/0013-spotlight-suggestions.md).

Do not request Computer Use permissions for implementation or investigation checks. Automated validation uses model/state tests, app-local actions and instrumentation, and bitmap exports of views owned by the test process. It must not capture the desktop or control other applications through global Accessibility, Screen Recording or Automation access.

Inspect exported content for completeness. A nonempty PNG or passing size/hash check does not prove that a layer-backed view was captured; render shared SwiftUI content components directly where native-host bitmap capture is incomplete, and record the narrower scope.

Keep rendered-layout evidence separate from real input-to-display timing, keyboard task success, VoiceOver and human comprehension. Use app-internal timing and native component tests for automated evidence; direct participant/manual walkthroughs supply the remaining task evidence. Those human checks are not a dependency on permission-based agent automation.

## Fixture and test strategy

Use disposable roots and repositories. Preserve fixture generators, expected semantic outcomes, and a manifest of OS/filesystem/tool versions.

Use unit/property tests for rule predicates, restic matching, coverage-state composition, aggregate attribution, plan normalization, and serialization/redaction. Use integration tests for filesystem metadata, content definitions, isolated restic repositories, Trash behavior, and journal reconciliation.

Signed-app tests on macOS 27 are required for privacy permissions, containers, helper registration if selected, and revocation. CI simulations cannot substitute for those observations. Cloud-provider and Time Machine destination tests need controlled manual/integration runs where automation cannot reproduce the platform behavior.

Do not use the real backup repository or personal data as a mutation fixture. Snapshot/exclusion experiments run against an isolated test destination and preserve its configuration for recovery.

## Investigation evidence

| Investigation | Retained checks | Evidence boundary |
| --- | --- | --- |
| [SP-001](spikes/001-macos-access-results.md) | 82 semantic/redaction checks across three launch modes | Native/user-level and ad-hoc application behavior; Developer ID/FDA/helper matrix remains open |
| [SP-002](spikes/002-filesystem-semantics-results.md) | 65 measurement-consistency checks | Local APFS/fork/cache/remount fixtures and warm 20,000-file walks; provider/compression/snapshot/scale gates remain open |
| [SP-003](spikes/003-restic-fidelity-results.md) | 92 oracle controls and 142 native static matcher examples | Pinned local restic behavior plus matching feasibility; end-to-end native conformance and broader versions/backends remain open |
| [SP-004](spikes/004-action-safety-results.md) | 135 action/capture/recovery controls | Local owned fixtures; exact-at-preview content freeze and production/provider durability are not established |
| [SP-005](spikes/005-classification-results.md) | 162 synthetic controls; 13 real-layout observations | Seven actual matches, five preserved predicate misses, one unavailable artifact; real app/native conformance remains open |
| [SP-006](spikes/006-index-scale-results.md) | 60 controls at 1m/5m entries plus pinned GRDB/view probes | Bounded component evidence; full-app RSS, visible feedback and VoiceOver remain open |
| [SP-007](spikes/007-duplicate-content-results.md) | 42 fork/content/metadata controls | Versioned digest, mutations, growth and cancellation checkpoints; provider/large-fork matrix remains open |
| [SP-008](spikes/008-coverage-interpretation-results.md) | 446 semantic controls, native build and two owned-view renders | Eleven fictional scenarios; no Computer Use dependency; human and assistive-technology task evidence remains separate |
| [Filesystem continuation](spikes/first-wave-continuations.md) | 62 controls | Case-sensitive APFS/HFS+ and actual restic mounted-boundary oracle; ExFAT creation failed and is unmeasured |
| [Matcher continuation](spikes/restic-conformance-continuation.md) | 788 bounded comparisons | 98 semantic disagreements and seven process-budget inconclusives are retained; verifier success confirms counterexamples, not conformance |

These checks harden contracts and supply regression examples. They do not constitute complete application acceptance. The result records and executable harnesses define their exact reproduction and source-hash boundaries.

## Performance budgets

These are proposed budgets to be measured and accepted or revised by SP-006, not existing benchmark results:

| Measure | Initial target | Conditions |
| --- | --- | --- |
| Large index | 1 million entries, plus a 5 million entry stress case | Generated corpus with documented depth/name/size distributions |
| Peak app resident memory | At most 512 MiB at 1 million entries | Includes active scan/explorer and bounded DB/render caches |
| Indexed folder navigation and first result page | p95 at most 200 ms | Completed local index, warm cache, bounded visible rows |
| Treemap interaction | p95 at most 100 ms for selection/hover feedback | Bounded visible nodes; layout work outside main actor |
| Cancellation | Stop scheduling new work within 1 second | An already blocked OS operation is reported separately |

Record hardware, macOS build, filesystem, provider state, cache state, file count, content bytes read, database size, CPU time, and wall time. Measure metadata scanning separately from content hashing and repository inspection. Avoid a fixed scan-throughput promise before the filesystem spike.

## Release gates

1. Every required 1.0 feature and ecosystem has mapped acceptance evidence.
2. Platform/access, filesystem semantics, restic compatibility, action safety, classification corpus, scaling, duplicate content, and coverage interpretation have resolved decisions or explicit accepted constraints.
3. Unknown states represent real uncertainty/denial, not an unimplemented required feature.
4. Unsafe false positives, stale-plan failures, secret leaks, and unsupported policy decisions block release.
5. Database/export versions, interruption handling, signed installation, notarization, accessibility and offline behavior are verified.
6. Specification, decisions, fixtures, compatibility declarations, and observed implementation behavior agree.

## Current-scan task validation

The automated usability suite runs on disposable folders only. It verifies one startup refresh, cancellation/unavailable fallback, explicit-folder precedence, read-only cache, pinned retention and restoration after scan deletion, stable unfiltered map scope and Other item totals, reverse sorting/keyset paging, automatic classification without duplicate reads, and invalid-filter recovery. Owned render flags include `--startup-preview`, `--cached-preview`, `--narrow-preview`, `--map-preview`, `--filtered-preview`, `--filters-preview`, and `--dark-preview`.

Manual acceptance remains: launch and choose a folder, reopen for refresh, open a folder through Finder, cancel/switch scanning, disconnect/reconnect the selected volume, find the largest folder, clear an invalid filter, inspect details in a compact popover, review search/backup/Trash consequences, restore and refresh. Repeat with keyboard and VoiceOver, and observe whether people distinguish dated cache, partial collection and completed observations. Record actual task success, focus behavior and interpretation; do not infer them from model tests or image exports.

## Layout review reproduction

Run the built application with `--render-fixture OUTPUT.png --minimum-preview` for a 1000×680-point owned view; omit the size flag for 1280×820 points. Additional fixtures include `--long-path-preview`, `--duplicates-preview`, `--backups-preview`, `--activity-preview`, `--definition-preview`, `--settings-preview` and `--plan-preview`. Combine `--scan-progress --dense-progress-preview` to check large display counters and collection warnings. Dense counters are synthetic UI data, not scan-performance measurements. Existing Spotlight, startup, storage and dark-appearance flags remain available.

Inspect filenames/parent paths, table space, icon/map-label contrast, warning readability and review/import action visibility. Review fixtures build inert plans and never execute them. [The layout manifest](implementation-evidence/verification-layout.json) records the final cases, inspected images, source and artifact hashes. Scene-native toolbars, sheet presentation/focus, active-folder expansion, increased text settings, keyboard and VoiceOver still require native manual checks.

## CLI host inspection

`python3 scripts/check-cli-inspection.py` exercises the release CLI on owned fixtures: project recognition, exact global-role binding, malformed/linked cache tags, one JSON line per path, absence of recursive totals or writes, indexed match streaming and stale-directory refusal. `ClassificationInspectionTests.swift` covers wide cache directories, bounded partial evidence, exact-signature ancestor symlinks and incomplete nearest-context boundaries.

For explicitly authorized read-only host checks, use `python3 scripts/probe-host-classification.py --output .build/host-probe`; `--scan` also writes a dedicated index outside the selected roots. The probe samples conventional locations and exact bound roles; it does not discover every cache, classify every indexed directory, execute producer commands, change settings or perform cleanup. Keep raw output private/local. The retained aggregate [host-inspection manifest](implementation-evidence/verification-host-inspection.json) distinguishes metadata timing, selected rule observations, declaration/location hints and unresolved coverage. Cache tag checks follow the [CACHEDIR.TAG specification](https://bford.info/cachedir/); a declaration is not verified ownership or a regeneration receipt.

## Automatic cache and tool-cleanup verification

The CLI fixture checks now cover automatic Homebrew location overrides, opt-out, whole-cache boundaries and fixed dry-run-only tool arguments. `CacheCleanupTests.swift` adds injected conventional homes without touching real caches, malformed/partial/link controls, deterministic discovery fingerprints, quoted executable/cache paths, copied environment equivalence, and the actual app's multi-batch persistence, fresh review and invalidation behavior.

Run `dirlume-cli brew-cleanup-preview --brew /absolute/path/to/brew [--cache /absolute/cache-root]` only for an explicitly selected executable. It requests Homebrew's dry run with a bounded controlled environment, using local formula definitions; warnings and partial/failed output must remain visible. Do not turn parsed prose into a trusted cleanup manifest, equate its estimate with scan allocation, or infer that old installed versions/logs/links are confined to the selected cache. Actual cleanup is an external copied command, with no Dirlume Trash recovery.

Owned render flags `--homebrew-preview` and `--homebrew-review-preview` exercise the suggestion and scrollable review. The review fixture calls an owned fake executable and uses synthetic output; it never invokes installed Homebrew. Combine with `--minimum-preview` and `--dark-preview`. [The retained manifest](implementation-evidence/verification-cache-cleanup.json) separates real host/tool observations, the full indexed pass, synthetic UI data and remaining native/human checks.

## Classifier format and state checks

`ClassifierExpansionTests.swift` covers pinned Python formats, exact tags/flags, Data offsets, missing/dotted source, nearest-context barriers, invalid/linked cache tags, typed regular artifacts, narrowed cache scopes, environment precedence, browser profile/state separation and the app's mixed-repository behavior. `scripts/check-cli-inspection.py` also checks Go/Gradle override discovery and Maven's explicit non-cleanup output.

Generate actual producer fixtures with explicitly selected installed runtimes:

```sh
python3 scripts/check-python-classification.py --python /path/to/python3.12 --python /path/to/python3.13 \
  --python /path/to/python3.14 --python /path/to/python3.15 --output .build/python-classification.json
```

The harness uses isolated/no-site/no-automatic-cache flags, compiles only authored temporary sources, never executes those sources, and deletes its fixture. It compares standard optimization/invalidation modes and corrupts owned headers for negative checks. It requires no package installation or network. The `--maven-inspector-preview` owned render flag shows mixed application state; combine with `--dark-preview`. [The classifier manifest](implementation-evidence/verification-classifier-expansion.json) separates synthetic, installed-producer, targeted-host and dated-index observations. None establishes complete recognition, source freshness or reclaimable bytes.


## Managed cache and diagnostic checks

`ManagedCacheTests.swift` covers uv supported bucket signatures and link rejection, Playwright completion markers and current Chromium/headless ARM64/x64 executable headers, unresolved formats, environment precedence, managed action overlaps, application planning and injected execution refusal before mutation. Diagnostic controls cover unknown owner roles, missing bindings, malformed/wide nearest contexts, partial structural budgets and unavailable/cloud metadata. No installed uv or Playwright command runs.

`python3 scripts/check-cli-inspection.py` has 64 checks including managed-category separation, custom paths, discovery opt-out, shell-quoted inert guidance and invalid marker/header diagnostics. The selected host probe records managed locations separately from reviewable artifacts and application state. An indexed pass retains stale-location counts and compares prior positive path/rule sets; it is not a controlled speed/recall benchmark.

Owned render flags `--managed-cache-preview`, `--managed-cache-inspector-preview` and `--diagnostic-preview` use authored cache markers and a nonexecuted format fixture. Combine with `--minimum-preview` or `--dark-preview`. [The managed-cache manifest](implementation-evidence/verification-managed-caches.json) retains aggregate results, reproduction flags and hashes. Native keyboard/VoiceOver and installed tool-version coverage remain manual gates.


## Scan warnings, checkpoint cost and classification profiling

`ScanRobustnessTests.swift` verifies completed warning-bearing scans replace the previous result, root-only unavailable and cancelled scopes remain unusable, retention/journal maintenance failure preserves the new result, issue lists and filtered walks preserve overrides/deletion, wildcard owner barriers stay intact, and candidate filters retain custom bindings. CLI fixtures cover issue inspection and separate `--profile` timings.

The native safety harness now checks recovery-only checkpoints, legacy indexed checkpoint promotion, truncated/corrupted artifact refusal, forced process death immediately after durable save, cancellation/worker teardown, and checkpoint IO failure that still produces a valid final scan. Run both `./scripts/check-native-safety.sh` and `SANITIZER=thread ./scripts/check-native-safety.sh` sequentially (they share build outputs). These tests do not establish physical power-loss durability.

Owned repeatable component comparisons:

```sh
python3 scripts/benchmark-checkpoints.py --baseline-ref 0fb0988 --entries 1000000 --rounds 3 --output .build/checkpoint-benchmark.json
python3 scripts/benchmark-classification.py --baseline-binary /path/to/previous/dirlume-cli --rounds 3 --output .build/classification-benchmark.json
```

A relocated Swift CLI also needs its matching `Dirlume_Classification.bundle` beside it. The classification fixture contains ordinary directories, valid projects and malformed nearer owner boundaries. It requires identical positive evidence and explicit persisted unknown results. The checkpoint comparison synthesizes native observations; it measures sorting, hashing, IO and publication, not filesystem enumeration. Neither fixture scans Home or modifies host caches.

Owned render flags `--scan-warning-preview` and `--scan-issues-preview` show authored collection issues and synthetic timing values, without desktop capture or native automation. The separately authorized live Home scan uses a dedicated index outside Home; its timing differs in workload/cache/activity from the user's earlier scan. [Retained evidence](implementation-evidence/verification-scan-robustness.json) separates controlled component measurements from live observations and remaining native/human gates.

## Incremental journal and file-backed observations

`Tests/NativeIndexSafety/journal.c`, run by both native sanitizer variants, checks new-record/name deltas, earlier-directory error patches and patch-only commits; byte-equivalent reconstruction; staged recovery; truncated last-frame boundaries; complete corruption/order/generation refusal; invalid child paths, extra roots and non-directory patches; and allocation failure preserving an existing heap buffer. Its large case grows from 450,000 to 700,000 records through unlinked work mappings and recovers all observations. A retained SQLite result survives an interleaved cursor that forces repeated read-map replacement. `StorageTests.swift` deliberately exits the instrumented helper after two committed frames, then reopens the real index store and verifies recovered state and the following scan's ID range. Run sanitizer variants sequentially because they share build outputs.

```sh
python3 scripts/benchmark-storage.py --baseline-ref 63dd2f8 --entries 10000000 --rounds 3 --output .build/storage-benchmark.json
```

This fixture compiles complete old/new native source trees, synthesizes varied measurements, reverse raw names and hard links, writes four increasing checkpoints, finalizes and builds all indexes, publishes a final v2 snapshot and fully validates/reopens it. It requires byte-identical final files. `/usr/bin/time -l` measures each fixture process's peak RSS, excluding the driver. It does not enumerate filesystem metadata or claim cold-cache, app-memory or full-application timing. Use `scripts/benchmark-scan.py` separately for an owned actual filesystem corpus. The old `benchmark-checkpoints.py` remains a whole-observation format-compatibility comparison; production incremental IO is measured by the new fixture.

Use `--scan-issues-preview --minimum-preview` (optionally `--dark-preview`) with the owned render harness to inspect the expanded timing/recovery explanation. [Decision 0019](decisions/0019-incremental-recovery-and-file-backed-observations.md) and [the retained manifest](implementation-evidence/verification-incremental-storage.json) separate synthetic controlled measurements, live Home/read observations, process-interruption tests and remaining physical power-loss, provider, native/human and signed-installation gates. Work storage increases reserved disk space and IO; heap fallback and compact sorting/index arrays mean memory is not capped independently of entry count.
