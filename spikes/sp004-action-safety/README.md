# SP-004 action safety probe

This experimental Swift harness tests filesystem-action preconditions and recovery on newly created owned fixtures. It is independent of production targets.

Run from the repository root as an ordinary user on macOS 27:

~~~sh
python3 spikes/sp004-action-safety/run.py
python3 spikes/sp004-action-safety/volume.py
python3 spikes/sp004-action-safety/verify.py --record-manifest
python3 spikes/sp004-action-safety/verify.py
~~~

The runner requires the Xcode Swift toolchain. It compiles Probe.swift with Swift 6 language mode and a macOS 27.0 target. The volume command creates and detaches its own 256 MiB APFS sparse image. No real volume is detached and no privilege escalation is used.

The runner exercises replacement and symlink races, descendant manifests, retained-copy mutations, staged capture/rollback, native Trash, collision recovery, cancellation, policy changes inside fixtures, and five forced-SIGKILL windows. A separate interference process replaces a reviewed leaf immediately before the native Trash call.

Native Trash is called only for uniquely named Dirlume-SP004 items created by this run. Returned Trash URLs are recorded privately for recovery; known owned items are moved back before fixture deletion. The runner neither scans nor empties Trash and never permanently deletes an item from Trash. Temporary data/journals/bookmarks stay under ignored .work directories and are removed after owned-item recovery.

## Evidence and verification

| File | Contents |
| --- | --- |
| evidence/observations.json | Native/race/policy/cost observations and crash reconciliation |
| evidence/volume.json | Isolated detach/path-reuse and cross-device-rename refusal |
| evidence/verification.json | Measurement-consistency checks |
| evidence/run-manifest.json | Source and artifact SHA-256 bindings |

The retained evidence contains synthetic names, booleans, error codes and measurements rather than personal/Trash paths or bookmark bytes. Reproduce a new oracle record with run.py --output, or deliberately refresh the retained records and their manifest through the commands above.

The retained run passes 135 measurement, source-binding, recovery and redaction controls across 22 controlled case records, five SIGKILL windows, and the isolated-volume cases.

## Boundaries

The containment guards in this probe establish ownership of synthetic fixtures; they are not a production containment implementation.

Staging uses a same-volume exclusive rename through held directory descriptors, then verifies the captured object. It cannot freeze writes through existing descriptors or hard links. A pre-capture check alone can move the wrong replacement; a directory root token alone misses descendant content changes.

A pre-persisted ordinary bookmark resolved the moved item in one local crash case, but only fresh identity/content checks allowed interpretation. The bookmark was stale. This is optional recovery evidence, not universal authority or a guarantee across providers, remounts or application privacy contexts.

SIGKILL testing measures process interruption, not power-loss durability. The data-fork-only digest cost is a feasibility measurement; SP-007 defines the complete duplicate/content contract. Signed application, remote/provider Trash, hostile same-user namespace manipulation, and in-flight disconnect behavior remain outside the measured boundary.

See the [result record](../../docs/spikes/004-action-safety-results.md) and [action-safety decision](../../docs/decisions/0005-action-safety.md).
