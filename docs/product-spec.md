# Dirlume 1.0 product specification

Dirlume answers three questions:

1. What is consuming my disk space?
2. What can I safely remove or stop backing up?
3. What important data is not adequately protected?

It combines disk analysis, cleanup intelligence, and backup-policy auditing. Backup execution, scheduling, repository maintenance, and restoration remain responsibilities of existing backup tools.

## Spotlight search suggestions

| ID | Requirement |
| --- | --- |
| R-SEARCH-001 | Offer Spotlight exclusion review separately from cleanup and backup decisions, using contextual generated/dependency/cache/temporary roles and at least 1,000 measured unique files from a completed, finalized scan. Rank by file count; bytes do not establish indexing cost. |
| R-SEARCH-002 | Suppress broad/system/user roots, hidden or `.noindex` paths, known package/provider scopes, unresolved identity, nonlocal filesystems and unknown descendant counts. These conservative filters do not claim an existing exclusion. |
| R-SEARCH-003 | Explain search consequences and hand off to System Settings → Spotlight → Search Privacy with copy/reveal actions and reversal instructions. Do not rename folders, add markers, write private preferences, or change volume indexing. |
| R-SEARCH-004 | Keep unknown, user-confirmed and independently verified evidence distinct. Missing search results and volume indexing status cannot establish folder policy. This implementation emits only unknown and user-confirmed. |
| R-SEARCH-005 | Persist dated manual choices separately from backup configuration, bind them to exact path/object/volume/boot, allow reset and reviewed filtering, revalidate before recording, and invalidate stale choices. Export evidence with the existing redaction boundary. |

The app does not measure churn, indexing CPU or performance savings. A confirmation records the user's review of Search Privacy, not a live policy query. [Decision 0013](decisions/0013-spotlight-suggestions.md) records the supported boundary and platform evidence.

## Platform and release scope

| ID | Requirement |
| --- | --- |
| R-PLAT-001 | Dirlume must target macOS 27.0 Golden Gate and later. |
| R-PLAT-002 | The complete feature set and all listed ecosystems must ship in 1.0. Internal milestones must not move ecosystem support into a later release. |
| R-PLAT-003 | Analysis and local reports must work without a network connection. Explicit repository inspection may require access to its destination. |

Apple identifies Golden Gate as macOS 27 and lists Apple silicon hardware as compatible. The working build target is arm64, with Swift 6 language mode and an Xcode toolchain supporting the macOS 27 SDK. [Platform references](sources.md)

The working distribution design is a Developer ID signed and notarized application distributed directly. Access behavior, signing identity, and any helper requirements are investigated in [SP-001](spikes/001-macos-access.md).

## Disk usage explorer

| ID | Requirement |
| --- | --- |
| R-SCAN-001 | Enumerate selected roots and record logical size, allocated size, file count, filesystem identity, and collection errors. |
| R-SCAN-002 | Show interactive WinDirStat-style treemap navigation synchronized with a sortable folder tree/table, breadcrumbs, and an inspector. |
| R-SCAN-003 | Support largest-file search and filters for volume/filesystem, file type, minimum size, hidden items, classification, and backup status. |
| R-SCAN-004 | Present partial, interrupted, inaccessible, changing, and disconnected roots explicitly. Unreadable content must not appear as empty or fully assessed. |
| R-SCAN-005 | Keep scanning cancellable and the explorer usable while collecting results. Scope boundaries, symlink behavior, and package presentation must be explicit. |

Logical and allocated bytes are separate measures. The explorer defaults to reported total size/allocation including resource forks and retains separately named data-fork measures for content/backup comparisons. Dirlume must not equate either with guaranteed space reclaimed by an action. Overlapping roots, hard links, and nested selections must not inflate unique totals.

## Artifact and cache recognition

| ID | Requirement |
| --- | --- |
| R-CLASS-001 | Detect generated dependencies, build outputs, caches, and temporary artifacts using contextual, versioned rules. A basename alone must not establish disposability. |
| R-CLASS-002 | Support JavaScript/TypeScript, Rust, Python, Swift/Xcode, Go, Gradle, Maven, and .NET in 1.0, including the artifact families in the classification specification. |
| R-CLASS-003 | Recognize common macOS and third-party application caches while distinguishing caches from application state and user content. |
| R-CLASS-004 | Explain owner/context evidence, confidence, regeneration conditions, and exceptions for each recommendation. Unresolved context must remain unknown or require review. |

The initial named application inventory and the exact rule corpus are open deliverables of SP-005. Rule-engine implementation alone does not fulfill R-CLASS-003.

## Duplicate finder

| ID | Requirement |
| --- | --- |
| R-DUP-001 | Find exact content duplicates through size grouping, staged fingerprints, and full content hashes, with an explicit macOS content definition. |
| R-DUP-002 | Distinguish hard links from redundant copies, reject changing/unreadable candidates, and disclose relevant metadata differences. |
| R-DUP-003 | Allow inspection and explicit retained-copy selection before creating cleanup actions. Revalidate both retained and removable copies at execution. |

Online-only content must not be downloaded as a side effect of ordinary scanning or duplicate discovery. A deliberate download workflow may enable later analysis.

## Backup auditing and coverage

| ID | Requirement |
| --- | --- |
| R-TM-001 | Audit effective Time Machine exclusion status, including inherited exclusions, and explain the exclusion origin when it can be established. Nonexistent/inaccessible targets must remain unknown even when a Boolean query reports not excluded. |
| R-TM-002 | Show selected backup destinations and basic backup status, including last completed backup information where accessible, with explicit unavailable and permission-limited states. |
| R-RESTIC-001 | Import backup definitions into a normalized model of sources, exclusions, execution context, and repository identity. |
| R-RESTIC-002 | Evaluate supported restic policy semantics against scanned files and identify unresolved inputs or unsupported behavior. |
| R-RESTIC-003 | Inspect relevant snapshot listings and compare intended coverage with observed files using explicit host, source, tag, and path mapping. |
| R-COV-001 | Show included/eligible, excluded, outside-scope, and unknown policy states independently from snapshot-confirmed evidence. |
| R-COV-002 | Preserve evidence dates, scope, completeness, snapshot identity, and the distinction between metadata comparison and content verification. |
| R-COV-003 | Assess important roots against user-visible protection requirements, including freshness and destination independence, without treating unknown as protected. |

The initial restic import boundary is a form, Dirlume JSON, exclusion files, and a restricted single-command import. The command is parsed as data. Wrapper formats such as resticprofile and autorestic are open importer candidates; support must be chosen explicitly rather than implied by generic configuration import.

## Recommendations and actions

| ID | Requirement |
| --- | --- |
| R-REC-001 | Recommend cleanup, exclusion, inclusion, or manual review with evidence, explanation, confidence, and consequences. |
| R-REC-002 | Combine overlapping findings without double-counting potential benefit. Classification confidence and action risk must remain distinct. |
| R-ACT-001 | Show exact filesystem targets, any reversible staging/capture effects, backup-policy changes, affected descendants, retained copies, estimated effects, recovery behavior and uncertainty before execution. |
| R-ACT-002 | Bind execution to the reviewed plan, revalidate targets/policy, and verify captured identity/content before final Trash. Changed or ambiguous targets must be refused before capture or held for review/recovery after capture; temporary movement must be reported. |
| R-ACT-003 | Use reversible same-volume capture and native Trash within supported scopes, preserve a phase-aware execution journal, and support cancellation and collision-safe recovery. Permanent deletion is outside 1.0 action scope. |
| R-ACT-004 | Apply supported Time Machine item exclusions; provide explicit plans/instructions for changes requiring broader scope or privileges. Export restic policy changes as separate files. |

Recommendations are deterministic and inspectable. A repository remote, cloud synchronization, or a locally stored snapshot does not by itself establish an independent, current backup.

## Reports and configuration exports

| ID | Requirement |
| --- | --- |
| R-EXPORT-001 | Export Markdown reports, versioned JSON findings/action plans, and restic exclusion files. |
| R-EXPORT-002 | Include collection times, completeness, rule/adapter versions, evidence, and unresolved findings. Exclude credentials and offer path redaction. |
| R-EXPORT-003 | Preview a generated exclusion file's policy effects and report any target that cannot be represented faithfully. |

## Interaction and privacy

| ID | Requirement |
| --- | --- |
| R-UX-001 | Support keyboard navigation and VoiceOver, with textual alternatives to treemap and color-only status communication. |
| R-UX-002 | Explain empty, scanning, partial, stale, permission-limited, offline, failed, and recovery states where the user encounters them. |
| R-PRIV-001 | Keep the scan index and analysis local. Store optional repository credentials in Keychain or use explicitly selected credential references, and redact logs/exports. |
| R-PRIV-002 | Collect metadata first. Bound manifest inspection and content hashing, avoid implicit cloud hydration, and do not evaluate imported scripts or embedded commands. |

## Primary journeys

1. **Understand usage:** select roots, inspect scope and access, scan, navigate the treemap/table, filter, and inspect the largest consumers.
2. **Review cleanup:** inspect artifact or duplicate evidence, choose targets and retained copies, review the complete action plan, execute, and inspect results.
3. **Audit protection:** import/select backup definitions, identify important roots and freshness requirements, inspect separate policy and snapshot indicators, and review gaps.
4. **Change policy:** inspect the exclusion/inclusion reason and descendant effects, review the proposed change, apply supported Time Machine changes or export restic changes, then reassess.
5. **Share findings:** choose report format and redaction, inspect the export, and save it to a selected location.

Acceptance scenarios and release gates are defined in [Verification](verification.md).

## Current-scan usability contract

First launch offers Home or a selected location. Returning launches refresh the last available local location once, with a preference to choose a location instead. Explicit folder-open requests select their own scope. Cached results are visibly dated and read-only for changes; failed or cancelled refreshes preserve the last usable completed scan. New installations retain one normal cache plus kept scans and unresolved recovery references, honoring existing retention choices. Generations are implementation details rather than primary navigation.

Disk usage leads with current location, scan date, measured sizes and actions. The folder map represents measured folder contents independently of table pagination and filters; Other items accounts for the measured remainder. Name/size headers sort the complete query in either direction. Details collapse into a side pane or compact popover; advanced filters have active labels, Clear filters and invalid-input feedback. Successful scans start cancellable bounded-context suggestion analysis, while duplicate hashing and repository inspection remain deliberate. See [decision 0014](decisions/0014-current-scan-workflow.md).
