# Exact duplicate content findings

Status: Inconclusive for the full provider/filesystem matrix; local content contract resolved

Date: 2026-10-27

## Measured result

The [runnable probe](../../spikes/sp007-duplicates/README.md) passed 42 controls on macOS 27.0.1. Swift 6/CryptoKit streaming digests matched an independently constructed Python SHA-256 envelope for each static fixture.

Evidence: [structured results and source hashes](../../spikes/sp007-duplicates/evidence/results.json)

| Case | Observation |
| --- | --- |
| Equal data, different resource-fork bytes | Full content hashes differed |
| Absent versus empty logical resource fork | Canonical content hashes matched |
| Same concatenated bytes split across different forks | Framed hashes differed |
| Unique xattr, Finder tag, mode or ACL | Content hashes matched while metadata differences remained visible |
| Hard-link aliases | Same object and same digest; not two redundant physical objects |
| APFS clone | Distinct object with the same logical content digest |
| Sparse zeros versus allocated zeros | Content digests matched |
| Same size and equal first/last samples, different middle | Sample fingerprint collided; full digest distinguished files |
| Data or resource mutation during read | Fresh before/after observations rejected the result |
| Symlink or directory | Reader rejected the target before content hashing |
| Resource fork larger than the stream buffer | Position-based native reads produced the independent expected digest |

The reader uses O_NOFOLLOW_ANY and a held descriptor for data/resource reads, with fresh identity/change checks before and after. The descriptor pins content reads to the opened object. It does not validate the full ancestor chain at final lookup, freeze writers or provide the action guarantees investigated in SP-004.

## Canonical content definition

Candidate version dirlume-forks-v1 hashes:

~~~text
ASCII DIRLUME-CONTENT + NUL + v1 + NUL
tag 0x01 + UInt64 big-endian data length + logical data bytes
tag 0x02 + UInt64 big-endian resource length + logical resource bytes
~~~

An absent resource fork is normalized to a zero-length logical fork, while its physical presence can remain metadata evidence. Lengths and tags prevent ambiguous concatenation.

The prototype streams both forks in 64 KiB chunks. The resource-fork API has a UInt32 offset; this prototype rejects unsupported larger offsets. Production must provide a verified alternative or retain an unknown result, never truncate. Fingerprints only reduce candidates; only a completed compatible full digest establishes a group.

Data reads are capped at the pre-read declared length plus an EOF probe, so growth cannot extend the work indefinitely. A growth fixture is rejected and a deterministic chunk-boundary cancellation request returns no digest. This exercises the cooperative checkpoint; full scheduler/blocked-I/O cancellation remains a separate integration gate.

## Metadata and action eligibility

Content equality is separate from permission/ownership, ACL, Finder information/tags, application xattrs, immutable/append flags, cloud state and package context. Differences in these dimensions require manual retained-copy review. Metadata read failure/unsupported fields cannot become equivalence.

Timestamps are change/evidence fields, not requirements that independent duplicate copies were created at the same time. Size/mtime or a data-only generation token cannot authorize reuse of a resource-inclusive digest.

The fixture observes mode, xattr, tag and ACL differences. It does not change a file to another owner, so ownership policy remains a conservative contract rather than a measured cross-owner operation. No metadata merging is implied by duplicate cleanup.

## Verified compression continuation

A disposable inline-zlib type-3 decmpfs fixture had UF_COMPRESSED set, a logical length of 21,504 bytes, and normal OS readback equal to the intended payload. Its content digest matched a plain file. Reported st_blocks allocation was zero, showing again why it must not be described as total physical cost or reclaimable bytes.

This answers one controlled-compression gap from SP-002. It does not validate resource-fork-backed compression or every compression type. Those formats can hide implementation resource forks; production must hash logical user-visible forks rather than compression storage structures.

The fixture layout was checked against [Apple's XNU decmpfs header](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/decmpfs.h) and the [libarchive writer](https://github.com/libarchive/libarchive/blob/master/libarchive/archive_write_disk_posix.c). Native streaming uses the documented [fgetxattr position behavior](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/fgetxattr.2.html).

## Remaining cases

Actual online-only provider items remain untested. The implementation direction is to skip dataless items and unknown provider content until explicit access is chosen; a synthetic guard does not prove no hydration on a real provider.

Other remaining cases are different owners/filesystems, resource forks beyond the tested offset range, resource-fork-backed compression, metadata-size limits, bounded cancellation and a production hash-cache policy. Known provider/storage ambiguity must remain unknown or manual review.

## Specification consequences

Fix the versioned two-fork content envelope, normalize empty logical forks, retain meaningful metadata differences, require fresh resource-aware change validation and keep sample matches distinct from exact groups. Integrate these into the domain/action contracts and AC-DUP-001 through AC-DUP-003.
