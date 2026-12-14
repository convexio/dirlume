# SP-002 filesystem accounting and identity results

Status: Inconclusive for the full charter

Date: 2026-10-27

The local APFS measurement, identity, traversal and revalidation questions have concrete answers. Controlled cloud hydration, actual mount triggers, verified compression, and snapshot-retention behavior remain unverified. These gaps limit those capabilities; they do not prevent implementing the resolved local APFS contracts.

Charter: [Filesystem accounting and identity](002-filesystem-semantics.md)

Decision: [Local APFS measurement and identity contracts](../decisions/0003-filesystem-semantics.md)

## Environment and reproducibility

| Item | Observed setup |
| --- | --- |
| Operating system | macOS 27.0.1, build 26A434 |
| Hardware | arm64, Mac16,5, 128 GiB RAM |
| Toolchain | Swift 6.4, Swift 6 language mode; macOS 27.0 SDK; optimized Swift/C builds |
| Primary fixture filesystem | Local case-insensitive APFS |
| Privilege | Logged-in non-root user |
| Remount fixture | Separately created 256 MiB APFS sparse image |
| Benchmark | 20,000 regular files of 128 bytes in 100 directories; five warm trials |

Run the commands in the [harness README](../../spikes/sp002-filesystem/README.md). Both evidence records contain collection times and SHA-256 maps of the executed source files. Generated fixtures, binaries and disk images were removed. The isolated image was detached successfully, and no source-volume snapshots, backup configuration, or user cloud files were modified.

Evidence:

- [Filesystem observations](../../spikes/sp002-filesystem/evidence/observations.json)
- [Isolated volume observations](../../spikes/sp002-filesystem/evidence/isolated-volume.json)
- [65 consistency checks](../../spikes/sp002-filesystem/evidence/verification.json)

## Local APFS decisions resolved

### Byte measures must distinguish forks

| Fixture | Data-fork logical | All-fork logical | Data-fork allocation | Reported all-fork allocation |
| --- | --- | --- | --- | --- |
| Ordinary file | 1,048,576 | 1,048,576 | 1,048,576 | 1,048,576 |
| Clone of ordinary file | 1,048,576 | 1,048,576 | 1,048,576 | 1,048,576 |
| Empty file | 0 | 0 | 0 | 0 |
| Sparse fixture after hole punch | 16,777,216 | 16,777,216 | 8,192 | 8,192 |
| File with 8,192-byte resource fork | 3 | 8,195 | 4,096 | 12,288 |

The resource-fork fixture is the important distinction: Foundation fileSize and native data length reported 3, while totalFileSize/native total size reported 8,195. Foundation fileAllocatedSize was 4,096; totalFileAllocatedSize/native total allocation was 12,288. POSIX st_blocks multiplied by 512 was also 12,288, so it must not be labeled data-fork allocation.

Use all-fork logical size and reported all-fork allocation for the default explorer. Keep data-fork logical length separately named for integrations and duplicate staging. Preserve the source/availability of each measure; missing data is not zero. Foundation total measures may include metadata according to their API contracts, so a fallback must retain its definition rather than silently claim equivalence to a native fork-only measure in untested metadata cases.

All-fork reported allocation is still not exclusive physical storage. The clone had its own inode and reported the full 1 MiB allocation while sharing content with its source. A mayShareFileContent value is evidence of possible sharing, not a shared-byte counter. No per-file reclaimable-size claim follows.

Directory totals should aggregate the declared entry measures. A directory's own POSIX st_size is not its descendants' content length; the package directory reported a small directory-record size and no Foundation regular-file byte values.

### Paths and objects need separate accounting

The overlapping root selection was root-a, root-b, and root-a/hidden. It produced 10 naive regular-file visits, 9 unique paths, and 8 unique objects. A repeated selected subtree accounts for one duplicate visit; a hard-link alias accounts for the remaining path/object difference.

Data-fork totals were 19,922,962 bytes naive, 19,922,960 bytes per unique path, and 18,874,384 bytes per unique object. Clones remained distinct objects.

The design must deduplicate overlapping entry scopes first and hard-link identities second. For an additive unique-object treemap, charge each object once to a deterministic representative entry in the selected scope and mark other links as non-owning contributions. Preserve each alias's actual file size in the inspector/path view. This attribution rule is a design decision informed by the arithmetic; it is not a filesystem property.

### Cached URLs cannot revalidate current state

A URL read before append retained fileSize=3, the old modification time, and the old generation value after the file grew to 100 bytes. A newly constructed URL, a URL after removeAllCachedResourceValues, and lstat reported 100.

After rename, the cached old URL still supplied the old 4-byte file metadata. Fresh lookup of that old path returned POSIX ENOENT and Cocoa error 260.

Fresh validation must construct/rebind current observations or clear caches explicitly and use fresh descriptor-relative/native checks for mutation preconditions. Neither an enumerator's prefetched values nor cached URL existence/identity is authorization to act.

### Identity and change evidence have distinct lifetimes

| Operation | Observation | Design consequence |
| --- | --- | --- |
| Hard link | Same native inode and opaque resource-ID bytes at different paths | Separate path occurrence from underlying object |
| Rename | Inode/resource identity preserved; ctime changed | Identity is not a path |
| Same-size overwrite | Inode, size and APFS fileContentIdentifier remained the same; fresh generation/ctime changed | Content identifier is not a digest or sufficient change token |
| Restore old mtime after overwrite | Size and mtime matched the earlier state; ctime still differed | Size plus mtime alone can miss a content change |
| Atomic replacement | Inode/resource identity changed at the same path | Rebind path and compare current object before action |
| Isolated image detach/reattach | Volume UUID hash, inode=16, length and timestamps remained; opaque resource-ID Data bytes changed | Opaque Foundation IDs cannot be persisted as universal durable keys |

The remount comparison hashes actual Data bytes, not object descriptions. That establishes a change in the observed encoding on this run; it does not make that encoding a public serialization contract.

The SDK separately documents that opaque file/volume identifiers are not persistent across restart and native file identifiers are not stable across every filesystem/mount. Persist volume UUID plus native file-ID observations as best-effort lookup evidence, and attach a launch/mount validity boundary. Reopening/remounting requires fresh binding and validation.

The observed POSIX st_gen values were zero; they are not a usable extra generation signal here. Combine nanosecond mtime/ctime, type, length, relevant flags, birth/object evidence where available, and optional fresh generation evidence. A hash cache also needs the content-definition version and resource-fork/metadata invalidation policy from SP-007.

### Scope and failure behavior

Foundation and bulk traversal preserved symlink entries without following a directory symlink or a self-cycle. The dangling link remained a readable link observation. Default Foundation enumeration traversed the .app package's Contents/Info.plist; skipsPackageDescendants removed those descendants.

An owned directory changed to mode 000 produced POSIX EACCES and Cocoa error 257. The parent entry remained visible, while the descendant assessment failed. The bulk scanner also reported EACCES and a non-success result. Inaccessible descendants must therefore contribute an explicit completeness/error state.

CaseName versus casename and composed versus decomposed accented names could not create distinct entries on this volume: exclusive creation returned EEXIST. This is not evidence about case-sensitive or normalization-sensitive filesystems. Do not use presentation strings with lossy normalization or case folding as identity.

Ordinary fixture entries reported isMountTrigger=false. No actual mount-trigger or file-provider item was tested, so these results do not prove that the chosen metadata key set avoids mounts or hydration in those environments.

### Enumeration implementation direction

| Method | Five-trial median | Scope |
| --- | --- | --- |
| Foundation enumerator with prefetched basic keys | 73.03 ms | Type, data length and allocation for 20,000 files |
| readdir plus lstat | 36.76 ms | POSIX type/length/allocation |
| getattrlistbulk | 15.04 ms | Native type, file ID, all/data-fork lengths and allocation |

All methods observed 20,100 entries, 20,000 regular files and 2,560,000 data bytes without benchmark errors. These are warm metadata-walk microbenchmarks on one machine; they do not measure disk-cold scanning, complete production metadata, database ingest, cloud providers, or the SP-006 million-entry UI budgets.

Prefer a bulk-first native scanner candidate for local APFS, with Foundation enrichment and a conservative fallback. Do not promote the experimental C parser into production unchanged. It has basic record/name checks but does not implement the complete per-object/common-returned-mask/error contract.

In particular, directory records omitted file attributes even with FSOPT_PACK_INVAL_ATTRS, while tested regular-file and symlink records returned them. Production parsing must validate length, alignment, returned masks, per-object layout, name offsets/NUL bounds and errors before interpreting fields. Missing unsupported attributes remain unknown; an unsupported bulk path requires a bounded fallback or an explicit incomplete state.

## Inconclusive cases and smallest next experiments

| Gap | Evidence or limitation | Next controlled experiment |
| --- | --- | --- |
| Cloud hydration | No controlled online-only provider fixture was available | Place known online-only files in a disposable provider account/root; observe provider/download state before and after each metadata key set, then content access |
| Actual mount triggers/firmlinks | Only ordinary symlinks and directories were present | Use an isolated trigger/firmlink setup and verify boundary behavior before enabling traversal/enrichment there |
| Verified compressed content | ditto --hfsCompression exited 0 but produced flags=0 and full reported allocation, with sharing evidence | Supply a verified decmpfs-compressed fixture and assert compression before comparing logical/fork/allocation measures |
| Snapshot-retained storage | fs_snapshot_create on the isolated image returned EPERM; snapshot deletion was not attempted | On a controlled test host with appropriate permission, create an image snapshot, unlink/overwrite a known file and measure retention without claiming general per-file exclusivity |
| Cross-filesystem/name semantics | Only case-insensitive APFS and its isolated image were measured | Run the fixture on case-sensitive APFS and another supported filesystem, retaining raw-name and returned-mask differences |
| Large/full scan scale | The benchmark is 20,000 files with a restricted metadata set | SP-006 must measure complete metadata plus index/rendering at 1 million and 5 million entries |

These are named verification gaps. Default provider/mount-sensitive traversal and content opening must remain conservative until their own evidence is established. No root, system privacy, real backup or cloud configuration was changed to bypass the gaps.

### Compression continuation

[SP-007](007-duplicate-content-results.md) subsequently created a verified inline-zlib decmpfs fixture with a compressed flag, expected logical readback and a digest equal to the plain representation. This resolves one controlled-compression case. It does not establish resource-fork-backed compression, provider behavior, or a complete allocation/metadata compatibility matrix.

## Specification amendments for integration

- R-SCAN-001 and domain observations: separate all-fork logical/allocation from data-fork length, preserve unavailable values and byte-measure provenance.
- R-SCAN-003 and treemap contracts: expose the selected measure and hard-link attribution; deduplicate overlapping paths before objects.
- R-SCAN-004/005: inaccessible descendants remain partial; package scanning and presentation are distinct; real triggers/providers need validated boundaries.
- Architecture: bulk-first local APFS candidate, bounded fallback/enrichment, complete returned-mask parser requirements, and no scale claim from this benchmark.
- Identity: native volume/file evidence with launch/mount rebinding; opaque IDs and content identifiers have narrower roles.
- R-ACT-002 and hash reuse: fresh native/current observations, no cached URL revalidation, stronger change tokens and SP-007 resource-fork policy.
- AC-SCAN-001 through AC-SCAN-004: add the measured fork/cache/remount examples and named provider/compression/snapshot gaps.

## Primary references

[Apple total allocated size](https://developer.apple.com/documentation/foundation/urlresourcevalues/totalfileallocatedsize) describes availability and possible metadata contribution. The exact local all-fork/data-fork distinction above is established by the paired fixture and native attributes.

[Apple generation identifiers](https://developer.apple.com/documentation/foundation/urlresourcevalues/generationidentifier) limits the file generation signal to data-fork changes; metadata/resource-fork rules need separate handling.

[Apple cached resource values](https://developer.apple.com/documentation/foundation/nsurl/removeallcachedresourcevalues%28%29) documents cache clearing and run-loop behavior. The synchronous stale-cache fixture deliberately does not rely on a run-loop pass.

[Apple file resource identifiers](https://developer.apple.com/documentation/foundation/urlresourcevalues/fileresourceidentifier) documents comparison and non-persistence across restart. The SDK's Foundation NSURL.h contracts and installed getattrlist(2), getattrlistbulk(2), clonefile(2), and fcntl(2) manuals were also inspected for field semantics and supported operations.
