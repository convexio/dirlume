# Dirlume experimental investigation harnesses

These probes support spec-first implementation. They are independent of production targets and retain sanitized evidence alongside reproducible source.

| Harness | Scope | Documentation |
| --- | --- | --- |
| [macOS access](sp001-macos-access/README.md) | Swift/native Time Machine queries and disposable item-exclusion fixtures in three launch contexts | [SP-001 results](../docs/spikes/001-macos-access-results.md) |
| [Filesystem semantics](sp002-filesystem/README.md) | Foundation/POSIX/bulk metadata, APFS fixtures, identity/remount and warm traversal comparison | [SP-002 results](../docs/spikes/002-filesystem-semantics-results.md) |
| [Restic fidelity](sp003-restic/README.md) | Disposable repository oracle, inert imports, literal exports, listing controls and native matcher feasibility | [SP-003 results](../docs/spikes/003-restic-fidelity-results.md) |
| [Action safety](sp004-action-safety/README.md) | Owned Trash/staging/collision/crash and volume fixtures | [SP-004 results](../docs/spikes/004-action-safety-results.md) |
| [Classification](sp005-classification/README.md) | Declarative synthetic rules plus isolated real tool artifacts | [SP-005 results](../docs/spikes/005-classification-results.md) |
| [Index scale](sp006-index-scale/README.md) | 1m/5m rows, SQLite/GRDB and hidden native views | [SP-006 results](../docs/spikes/006-index-scale-results.md) |
| [Exact duplicates](sp007-duplicates/README.md) | Logical fork hashing, metadata/mutation/representation controls | [SP-007 results](../docs/spikes/007-duplicate-content-results.md) |
| [Coverage study](sp008-coverage/README.md) | Native fictional scenarios, semantic model and human-study protocol | [SP-008 results](../docs/spikes/008-coverage-interpretation-results.md) |
| [Filesystem continuation](first-wave-continuations/README.md) | APFS/HFS+ capabilities and actual restic mounted-device boundary | [Continuation results](../docs/spikes/first-wave-continuations.md) |
| [Matcher continuation](restic-conformance-continuation/README.md) | Pinned Go comparison, malformed/Unicode/generated/budget cases | [Conformance failures](../docs/spikes/restic-conformance-continuation.md) |

Use each harness README for its commands and prerequisites. Build products and disposable fixtures belong in ignored work directories. Evidence records include measured boundaries and source hashes; verifiers check retained observations, while runners collect new observations.

The consolidated [investigation findings](../docs/spikes/investigation-results.md) describe adopted contracts and remaining validation. A passing local probe does not close its untested OS/access/provider/backend/human matrix.
