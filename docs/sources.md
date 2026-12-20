# Primary design references

References were consulted on 2026-10-27. Platform/tool documentation establishes candidate behavior; the spike results must record observed behavior on the supported macOS and tool versions.

## Platform and native APIs

| Reference | Supports |
| --- | --- |
| [Apple Golden Gate compatibility](https://support.apple.com/en-us/127255) | Golden Gate is macOS 27; supported hardware is Apple silicon |
| [Xcode SDK and system requirements](https://developer.apple.com/xcode/system-requirements/) | macOS 27 SDK/toolchain availability and Swift 6 language mode |
| [Apple filesystem access](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) | User-selected access, bookmarks, Full Disk Access, and other access restrictions |
| [Apple Full Disk Access changes](https://developer.apple.com/news/?id=p6zjojqw) | Additional access controls announced in October 2026; current behavior requires validation |
| [Effective backup exclusion query](https://developer.apple.com/documentation/coreservices/1443602-csbackupisitemexcluded) | Effective Time Machine exclusion can include ancestors |
| [Backup exclusion mutation](https://developer.apple.com/documentation/coreservices/1445043-csbackupsetitemexcluded) | Item versus path exclusions and privilege differences |
| [Backup exclusion resource property](https://developer.apple.com/documentation/foundation/urlresourcekey/isexcludedfrombackupkey) | Item metadata supporting the audit; not proof of completed backup |
| [Allocated file size](https://developer.apple.com/documentation/foundation/urlresourcekey/fileallocatedsizekey) | Filesystem-reported allocated size and related shared-content properties |
| [Apple disk usage guidance](https://developer.apple.com/documentation/xcode/reducing-your-app-s-disk-usage) | APFS clone behavior and the difference between cloud eviction and deletion |
| [Service management](https://developer.apple.com/documentation/servicemanagement/smappservice) | Supported registration/control of bundled helpers |
| [Spotlight Search Privacy](https://support.apple.com/en-gb/guide/mac-help/mchl1bb43b84/26/mac/26) | Manual folder/disk exclusion, reversal and broad-exclusion search consequences |
| [Spotlight indexing guidance](https://support.apple.com/en-us/102321) | Asynchronous indexing; absent search results are not folder policy evidence |
| [Core Spotlight](https://developer.apple.com/documentation/CoreSpotlight) | App-owned searchable content; no established general folder privacy interface for this workflow |

The installed tmutil(8) manual was inspected on a macOS 27.0.1 development machine. It documents destinationinfo, isexcluded, exclusion kinds, and privilege requirements for several history queries. This is input to SP-001, not a completed signed-app capability test. Each experiment must capture the applicable command help/manual and OS build.

[SP-001 observations](spikes/001-macos-access-results.md) additionally show non-root history success in some contexts and LaunchServices privacy denial, so the manual alone does not establish that a helper is necessary. [SP-002 observations](spikes/002-filesystem-semantics-results.md) record paired fork measures, cached-resource behavior, remount identity and the limits of native/Foundation equivalence.

## Restic

| Reference | Supports |
| --- | --- |
| [Restic backup and exclusion documentation](https://restic.readthedocs.io/en/stable/040_backup.html) | Policy options, source behavior, exclusions and filesystem boundaries |
| [Restic scripting and JSON documentation](https://restic.readthedocs.io/en/stable/075_scripting.html) | Structured metadata, streaming formats, environment and failure handling |
| [Restic 0.19.1 matcher tests](https://github.com/restic/restic/blob/v0.19.1/internal/filter/filter_test.go) | Version-pinned matching examples for compatibility investigation |
| [Restic source and license](https://github.com/restic/restic) | Implementation reference and notices for any adapted code/tests |

The stable documentation identified itself as restic 0.19.1 when consulted. This is a research baseline, not a declaration that Dirlume already supports that version. SP-003 must select and record the supported range and capture version-pinned evidence.

[SP-003 observations](spikes/003-restic-fidelity-results.md) use a pinned installed 0.19.1 binary and retained upstream examples. They distinguish measured local parity from unverified production conformance, versions, transports and cloud/filesystem cases.

## Working dependency

[GRDB](https://github.com/groue/GRDB.swift) is the proposed SQLite toolkit. SP-006 measured a pinned adapter against bounded queries, migration and snapshot isolation; full-app ingestion/resource acceptance remains open.

## Investigation evidence

[All eight result records](spikes/investigation-results.md) link executed sources, sanitized observations, primary vendor references and bounded decisions. In particular, classification distinguishes its synthetic corpus from real tool-layout misses, scale distinguishes native/GRDB/offscreen components from app acceptance, and the coverage study records zero human participants.

The [filesystem continuation](spikes/first-wave-continuations.md) records case-sensitive APFS and journaled HFS+ capabilities and mounted device identity. [SP-007](spikes/007-duplicate-content-results.md) verifies one inline-compression/fork-content fixture. Provider and other compression matrices remain open.

The [matcher continuation](spikes/restic-conformance-continuation.md) calls official pinned Go filter code and retains native counterexamples, runtime/Unicode versions and process-budget limits. Its failed conformance overrides any broad inference from the earlier static-example pass.
