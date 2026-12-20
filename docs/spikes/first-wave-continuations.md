# First-wave filesystem continuation

On 2026-10-27 an ordinary user ran the filesystem measurements on macOS 27.0.1 build 26A434, arm64, using Swift 6.4 in Swift 6 mode with a macOS 27.0 target.

## Scope and reproduction

This continuation of [SP-002](002-filesystem-semantics-results.md) measures disposable disk images and synthetic files. Dirlume audits only Time Machine exclusions for backup purposes. `convexio/seponio` exclusively owns and tests restic backup behavior, including traversal across mounts.

The [harness README](../../spikes/first-wave-continuations/README.md) explains how to verify the retained [filesystem observations](../../spikes/first-wave-continuations/evidence/observations.json) or collect new ones. The [verification report](../../spikes/first-wave-continuations/evidence/verification.json) covers 47 checks. The [manifest](../../spikes/first-wave-continuations/evidence/run-manifest.json) records the current source and artifact hashes.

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

## Mounted device identity

The mounted APFS image and its parent directory had different `st_dev` values. The image file itself was on the parent directory's device. Distinct filesystem identifiers alone cannot establish independent physical storage.

## Specification implications

- R-SCAN-001/003 and the domain model: retain volume-specific name/capability and measurement definitions; preserve unknown/unsupported states.
- Scanner query/index design: case handling must follow the observed volume; preserve original/raw names and avoid presentation-normalized identity keys.
- File measurement: the measured HFS+ native-fork case supports the same data/total distinctions while clone/sparse behavior differs.

## Remaining boundary

Cloud/FileProvider hydration, Developer ID/FDA lifecycle, power-loss durability, actual ExFAT behavior, and the complete cross-filesystem feature matrix remain unverified. All successfully attached owned images were detached and removed.
