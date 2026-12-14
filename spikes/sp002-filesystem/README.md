# SP-002 filesystem probe

This experimental harness creates disposable fixtures, compares Swift Foundation/POSIX and native bulk metadata, records sanitized evidence, and removes its generated files and executables.

Run from the repository root on macOS 27 as a non-root user:

~~~sh
python3 spikes/sp002-filesystem/run.py
python3 spikes/sp002-filesystem/isolated_volume.py
python3 spikes/sp002-filesystem/verify.py
~~~

The first command compiles Probe.swift and bulk_scan.c with the selected Xcode toolchain, creates the fixture corpus and 20,000-file benchmark, and writes evidence/observations.json. It needs roughly 100 MiB of temporary working storage. An optional --temporary-parent argument selects a controlled volume for a newly created temporary directory.

The second command creates its own 256 MiB APFS sparse image, tests identity across detach/reattach and unprivileged snapshot capability, detaches the image, removes the image, and writes evidence/isolated-volume.json. It does not create a snapshot of any source/user volume. The observed snapshot-creation call was denied; no privilege escalation is attempted.

The verifier checks that archived measurements support the documented conclusions. Its checks are tied to the measured local APFS fixture and are not a general cross-filesystem compatibility suite.

## Retained evidence

| File | Contents |
| --- | --- |
| evidence/observations.json | Metadata, stale-cache and identity sequences, scope accounting, five warm benchmark trials, compression attempt, environment and executed-source hashes |
| evidence/isolated-volume.json | Remount identity comparison, denied snapshot attempt, cleanup result and executed-source hashes |
| evidence/verification.json | Successful measurement-consistency checks |

Evidence uses relative synthetic fixture names. Opaque identifiers and volume UUIDs are represented by hashes; the Foundation resource identifier uses raw Data bytes where available and explicitly identifies fallback encoding. Generated data, binaries and disk images are not retained.

## Experimental limits

The bulk parser is a local-fixture benchmark prototype. It has basic record/name bounds checks and rejects partial file-attribute masks, but assumes the requested common layout under the tested flags. Production parsing requires complete returned-mask/type-aware handling, unsupported-attribute states, error-first decoding, alignment/bounds validation, and a conservative fallback.

The benchmark is 20,000 tiny files in 100 directories, measured warm on one APFS machine. It is not the million-entry index/rendering acceptance test in SP-006.

Cloud/file-provider hydration and actual mount triggers were not exercised. The compression command returned success but did not yield a compressed file. Snapshot creation returned EPERM, so snapshot-retained storage was not measured.

See the [result record](../../docs/spikes/002-filesystem-semantics-results.md) and [local APFS decision](../../docs/decisions/0003-filesystem-semantics.md).
