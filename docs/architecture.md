# Dirlume implementation architecture

The working design uses Swift 6, a native macOS interface, and a persistent filesystem index. Analysis produces evidence; recommendations turn evidence into plans; a separate executor applies reviewed actions. Library and rendering choices remain subject to the spike decisions below.

The implemented collector/storage path is recorded in [Decision 0011](decisions/0011-native-scan-index.md): native observations and compact materialized snapshots, with a SQLite catalog/analysis layer. [Decision 0020](decisions/0020-single-collector.md) replaces the conservative Swift fallback: the C collector handles every new scan, using `getattrlistbulk` on local APFS and a portable `readdir`/`fstatat` mode elsewhere. Operational behavior is summarized in [Scanning](scanning.md). Its retained parity and memory measurements are bounded local evidence; the full application acceptance gates remain in force.

## Platform and application structure

Use macOS 27.0 as the deployment target throughout app, package, helper, and test-host configuration. Build an arm64 application. Use SwiftUI for window structure, navigation, settings, and inspectors. Prototype both SwiftUI and AppKit options before fixing the large table/outline and treemap implementation.

Use a thin Xcode application target and a local Swift package containing domain and service modules. [SP-006](spikes/006-index-scale-results.md) supports SQLite/GRDB, explicit migrations, WAL snapshot readers and bounded indexed queries. The measured native index and separate GRDB adapter are not full-app memory/throughput acceptance.

| Module | Responsibilities |
| --- | --- |
| DirlumeCore | Typed identifiers, domain values, evidence/provenance, service protocols |
| FilesystemIndex | Enumeration, metadata collection, directory aggregation, scope and index queries |
| Classification | Project/application context discovery, declarative rules, explanations |
| DuplicateAnalysis | Candidate grouping, fingerprints, full hashing, verified duplicate evidence |
| BackupAudit | Time Machine and restic adapters, policy evaluation, snapshot joins |
| Recommendations | Deterministic findings, risk and benefit assessment, overlap handling |
| ActionPlanning | Plan construction, previews, revalidation, execution and recovery journal |
| Reporting | Markdown/JSON rendering (one renderer for whole and streamed reports), redaction, restic exclusion generation |
| Analysis | The shared walk → classify → batch-save, restic policy and report-export loops used by both the app and CLI |
| DirlumeApp | Presentation, navigation, accessible interactions, task coordination |

Adapters depend on core protocols. UI types must not leak into domain models. Mutation interfaces must not be callable through scan or audit protocols.

## Evidence flow

~~~mermaid
flowchart TD
    FS[Filesystem observations] --> IDX[Versioned local index]
    IDX --> CLS[Contextual classification]
    CLS --> IDX
    TM[Time Machine policy and status] --> IDX
    RESTIC[Restic definitions and snapshots] --> IDX
    IDX --> DUP[Duplicate analysis]
    DUP --> IDX
    IDX --> UI[Explorer and reports]
    IDX --> REC[Recommendations]
    REC --> PLAN[Immutable action plan]
    PLAN --> PREVIEW[Reviewed preview]
    PREVIEW --> EXEC[Revalidation and execution]
    EXEC --> JOURNAL[Per-operation journal and invalidation]
    JOURNAL --> IDX
~~~

## Scanning and indexing

[SP-002](spikes/002-filesystem-semantics-results.md) supported a bulk-first native scanner for local APFS. The implementation now uses one C collector for every root, with a portable enumeration mode for other filesystems ([decision 0020](decisions/0020-single-collector.md)); there is no separate fallback scanner. Its warm 20,000-file walk is a feasibility measurement, not the complete-metadata or million-entry acceptance test. Preserve a protocol boundary and verify the final parser and scale behavior before fixing the production implementation.

Bulk decoding must validate returned masks, per-object field layout, record alignment/length, name offsets/NUL bounds and per-entry errors before interpreting values. Unsupported attributes remain unknown. The experimental parser is not a production library.

The scanner should:

- Traverse iteratively with bounded queues; avoid creating a task for every file.
- Collect metadata before opening file contents and batch inserts/updates.
- Keep total-file and data-fork byte measures separate; do not substitute st_size or data-fork allocation for the explorer's total-file measures.
- Record directory entries separately from physical file identity.
- Avoid symlink traversal and mount-trigger traversal by default.
- Treat package contents as scanned data with a package-aware UI boundary.
- Record errors and capability limits alongside successful observations.
- Aggregate directories in the database without materializing every descendant in UI memory.
- Deduplicate overlapping selected roots while retaining their presentation associations.

Deduplicate overlapping path visits before deduplicating hard-link objects. Preserve path and unique-object accounting. In an additive unique-object treemap, assign each object to a deterministic representative entry within the selected scope and explain non-owning aliases; the path inspector still shows each alias's actual file size. Clones remain distinct objects with possible shared storage.

Directory content totals aggregate declared descendant measures. A directory's own st_size is a structural record size, not its descendants' length; any filesystem structural/unsupported metadata must stay outside those content totals or appear in separately explained buckets.

Each scan has a generation and collection interval. In-progress and completed generations must remain distinguishable. Cancellation preserves an explicitly incomplete generation. Reopening the app must not present an interrupted generation as a completed scan.

Rescans and action results invalidate affected observations. A persistent file-event monitor may mark subtrees dirty, but event delivery does not establish that unchanged cached metadata is still valid. The exact rescan strategy is decided in SP-002/SP-006.

Do not reuse cached Foundation URL resource values for rescans, hash validation, or action preflight. Fresh URLs or explicit resource-cache clearing are required before collecting current metadata; content identifiers and shared-content hints do not replace content hashes.

## Concurrency and resource control

Use a main-actor presentation model and bounded workers for blocking filesystem calls and content reads. Database writes use a controlled writer; queries return bounded result pages and aggregate projections.

Scanning, manifest inspection, backup listing, and hashing are separately cancellable work classes. Hashing should not starve interactive metadata queries. Apply backpressure between enumeration and persistence. Expose measured progress and encountered errors rather than a fabricated percentage when the total is unknown.

Bound SQL connection caches, result pages, visible geometry and publication frequency independently. Coalesce presentation updates instead of rebuilding a view model per ingested row. CPU-bound SQL interruption is a measured component; blocked filesystem/provider cancellation remains a separate limit.

Treat process stdout/stderr as streams. Drain both, bound retained diagnostics, handle cancellation and timeouts, and keep credentials out of process arguments and logs.

## Persistence and invalidation

The conceptual model is defined in [Domain model](domain-model.md). Storage must support:

- Parent/child and largest-file queries scoped to a generation and selected roots.
- Logical/allocated aggregation with explicit hard-link attribution.
- Classification provenance by rule-pack version.
- Hash reuse only for a compatible algorithm/content definition and valid change token.
- Backup observations keyed by definition version, snapshot, scope, and collection time.
- Action plan references and durable per-operation journal updates.

Full paths should be derived or selectively materialized rather than repeatedly copied into every analysis table. Preserve original path components and filesystem semantics; lossy case folding or Unicode normalization must not change identity. Persist identifier type and mount/session validity; opaque Foundation identifiers alone must not authorize cross-launch cache reuse or actions.

Retain raw filesystem name bytes separately from display/sort text. Do not use Swift String canonical equality or a globally case-folded key to identify path occurrences. Scope capability and fallback decisions to the actual volume; HFS+ clone rejection or unavailable sparse metadata cannot become an APFS-style successful observation.

Index, rule, adapter, and export schema versions are separate. A rule update can invalidate classification without forcing a filesystem rescan; a changed backup definition invalidates its policy evaluation without erasing historical snapshot evidence.

Use indexes matching parent/generation/filter/sort scope and a stable ID tie-breaker. Keyset cursors bind generation, scope and filter/order definition. Match each tie direction explicitly: logical descending plus ID ascending requires a lower logical value or a greater ID at equal logical value.

Materialize directory aggregates by generation. Do not put recursive rollups or large SUM queries on interaction paths; show dirty/partial state while workers refresh them. Publish entries and aggregates coherently so a reader never mixes generations. The local 1m/5m experiments validate bounded queries and small invalidation examples; full schema, deep changes and long mixed workloads remain gates.

## macOS access and helpers

The core application runs as the logged-in user. It must model POSIX/ACL, privacy, Full Disk Access, container, volume, and cloud-access failures independently where the OS makes that distinction observable.

Full Disk Access does not imply root or universal filesystem access. Persist access/bookmark data only where the chosen distribution/access model requires it. Validate behavior in a signed app on macOS 27, including revocation and relaunch. [Access references](sources.md)

Whether a privileged helper is necessary remains **open** after [SP-001](spikes/001-macos-access-results.md). Non-root terminal/direct history success and LaunchServices privacy denial do not establish the packaged application's final privilege needs. The next gate is a stable Developer ID app with controlled Full Disk Access and an isolated destination. If a helper is selected, it must use supported service management, authenticate clients, expose a fixed read-only query interface, and reject caller-selected executables or arbitrary arguments. The helper must not scan as root or perform cleanup. Its denied/unavailable state must leave the unprivileged features usable.

## Process integration and credentials

Restic is a selected installed executable with a recorded version and explicit compatibility declaration. [SP-003](spikes/003-restic-fidelity-results.md) uses 0.19.1 as the measured baseline. Its regex-based native prototype is not conformant under the broader continuation and must not evaluate production policy. Choose between a faithful Go-semantics Swift implementation and a bounded pinned helper only after conformance/resource evidence; the evaluator implementation remains open. Build argument arrays directly. Importers never invoke a shell or run setup hooks/password commands discovered in configuration.

Repository inspection is explicit. The runtime command surface is version detection and approved metadata queries such as snapshots and ls. Repository locks or local restic cache writes may occur as part of the tool's own operation; Dirlume must not present that as a zero-I/O operation.

Use Keychain or explicit credential-file references, with a controlled child-process environment. Restic backends can launch transport programs; SP-003 must define the supported backends and command-bearing settings before enabling them.

Preserve restic policy grouping and provenance during normalization. Exclusion-file patterns append after command-line patterns within their case-sensitivity group, regardless of the flags' textual positions. Case-sensitive and insensitive groups are evaluated separately; a negation in one cannot cancel the other. A single interleaved glob list loses this behavior.

## Interface and export structure

The working window layout has a root/task sidebar, synchronized treemap and tree/table, and an evidence inspector. Selection is a stable entry reference rather than a transient row index. Sorting, filtering, scope, and selected byte measure must be visible. AppKit/SwiftUI table and treemap choices remain open: SP-006's hidden-window outliers do not establish a visible-performance winner or VoiceOver acceptance.

Treemap layout runs off the main actor and renders bounded visible nodes. Small rectangles may aggregate into an explained remainder. The accessible table preserves access to the underlying items regardless of treemap rendering thresholds.

Reports read a consistent evidence selection and record its generation. Restic exclusion output is generated separately from existing configuration, evaluated against the index, and accompanied by adoption instructions. [Actions and safety](actions-and-safety.md) defines the preview boundary.
