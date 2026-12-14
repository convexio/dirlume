# First-wave filesystem and mounted-boundary continuations

Date: 2026-10-27

Status: Bounded case-sensitive APFS, journaled HFS+ and local restic mounted-boundary questions answered; broader compatibility remains open

## Scope and reproduction

The continuation addresses feasible gaps from [SP-002](002-filesystem-semantics-results.md) and [SP-003](003-restic-fidelity-results.md). It uses newly created disk images, owned synthetic files and a new local restic repository. No real backup, user root, credentials, cloud data, privilege grant or source-volume snapshot was used.

The [harness README](../../spikes/first-wave-continuations/README.md) gives commands. Retained [observations](../../spikes/first-wave-continuations/evidence/observations.json), [verification](../../spikes/first-wave-continuations/evidence/verification.json) and [source/artifact manifest](../../spikes/first-wave-continuations/evidence/run-manifest.json) define the measured boundary.

Environment: macOS 27.0.1 build 26A434, arm64, Swift 6.4 in Swift 6 mode with a macOS 27.0 target, installed restic 0.19.1. All operations ran as the ordinary user.

The retained run passes 62 measurement, source-binding, cleanup, environment and redaction controls.

The restic environment preserves the existing HOME unchanged when present and uses an explicit owned --cache-dir. Repository and source paths are also explicit; inherited RESTIC settings and credentials are excluded. This result does not depend on redirecting or simulating a missing user home.

## Filesystem image results

| Behavior | Case-sensitive APFS | Journaled HFS+ |
| --- | --- | --- |
| Image creation/attach/detach | Succeeded | Succeeded |
| Case.txt versus case.txt | Two distinct objects | Second exclusive create failed EEXIST; same object on lookup |
| Composed versus decomposed equivalent Unicode name | Second create failed EEXIST; same object | Second create failed EEXIST; same object |
| Raw directory spelling for Unicode fixture | Preserved the first composed spelling | Returned decomposed UTF-8 |
| Resource fork and owned xattr | Set/read succeeded | Set/read succeeded |
| Native hard link and symbolic link | Succeeded | Succeeded |
| clonefile | Succeeded | Failed ENOTSUP |
| Sparse-style 16 MiB file | Reported sparse and allocated less than logical length | Allocated the full logical length |
| Foundation isSparse for sparse-style file | True | Unavailable/null, preserved as unknown |

Both Foundation enumeration and direct readdir observations agreed on the recorded UTF-8 name bytes. Case sensitivity is a volume capability; do not apply a global case-folded name key.

The composed/decomposed strings compared equal as Swift Strings while their UTF-8 bytes differed. On these two filesystems they resolved to the same object, but that result must not be generalized to untested filesystems. Preserve original/raw filename representation and bind entries to filesystem/object observations rather than using lossy presentation normalization as identity.

The resource-fork fixture had 3 data bytes and an 8,192-byte resource fork. Both formats reported 3 data-fork logical bytes, 8,195 total logical bytes, 4,096 data-fork allocated bytes and 12,288 total reported allocation bytes. POSIX st_blocks multiplied by 512 matched the total allocation in this fixture. No AppleDouble sidecars appeared.

These paired values corroborate one native-fork case; they do not prove all native/Foundation metadata totals are equivalent. The HFS+ unsupported clone and unavailable isSparse results also demonstrate why capability failures and null metadata must not become zero-sized or false-valued successful observations.

## ExFAT attempt

ExFAT image creation returned exit 1 for both a sparse/default-layout recipe and a UDIF/MBR layout recipe. The quiet commands returned no explanatory stdout/stderr. No ExFAT image was attached or measured.

This is an image-creation limitation in the recorded environment, not evidence that macOS or Dirlume cannot support ExFAT. HFS+ supplies the requested additional measured filesystem; ExFAT remains a separate compatibility case.

## Actual restic filesystem boundary

The source root was on the host filesystem. A new case-sensitive APFS image was mounted at its child directory. Native st_dev values differed. The image backing file itself was on the source device, so the boundary does not establish independent physical storage.

The fixture contained exactly one regular file outside the mount and one inside it. System-created volume metadata directories were explicitly excluded. Every initialization, backup and recursive-listing command exited zero.

| Backup definition | Host file | Mounted file | Regular files listed |
| --- | --- | --- | --- |
| Source root, ordinary traversal | Present | Present | 2 |
| Source root with --one-file-system | Present | Absent | 1 |
| Source root and mounted root explicitly supplied, with --one-file-system | Present | Present | 2 |

The oracle used full newly created snapshot IDs and recursive listings. It did not infer success from configuration alone.

Policy evaluation must establish a starting filesystem for each explicit source root. A nested filesystem is excluded during traversal under --one-file-system, while independently supplying that mounted directory makes it an explicit source with its own boundary. This result closes the previously unmeasured local mounted-boundary case for the recorded restic version.

Traversal filesystem identity and backup destination independence are separate evidence. Different device/volume IDs can still represent an image backed by the same source storage.

## Specification implications

- R-SCAN-001/003 and the domain model: retain volume-specific name/capability and measurement definitions; preserve unknown/unsupported states.
- Scanner query/index design: case handling must follow the observed volume; preserve original/raw names and avoid presentation-normalized identity keys.
- File measurement: the measured HFS+ native-fork case supports the same data/total distinctions while clone/sparse behavior differs.
- R-RESTIC-002: evaluate --one-file-system relative to every explicit source and honor the mounted-source exception.
- R-COV-003: a different mounted filesystem ID does not establish independent backup storage.
- Verification: add case-sensitive APFS/HFS+ raw-name/capability fixtures and the real mounted restic three-case corpus.

## Remaining boundary

Cloud/FileProvider hydration, Developer ID/FDA lifecycle, power-loss durability, remote backends, other restic versions, actual ExFAT behavior, and the complete cross-filesystem feature matrix remain unverified. All successfully attached owned images were detached and removed.
