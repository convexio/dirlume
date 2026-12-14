# Scanning, totals, recovery and storage

This page describes the implemented scan path as users and operators observe it. Design rationale lives in decisions [0011](decisions/0011-native-scan-index.md), [0012](decisions/0012-evidence-recovery-lifecycle.md), [0014](decisions/0014-current-scan-workflow.md), [0018](decisions/0018-scan-warnings-checkpoints-and-classification-performance.md), [0019](decisions/0019-incremental-recovery-and-file-backed-observations.md) and [0020](decisions/0020-single-collector.md).

## Collector

Every new scan, in the app and the CLI, runs the single C collector in `Sources/NativeIndex` and publishes a compact, checksummed snapshot with completed browse indexes. Each root picks one enumeration mode:

- **Bulk:** local APFS directory roots use `getattrlistbulk`.
- **Portable:** every other filesystem uses `readdir` plus `fstatat`/`getattrlistat` on the already opened directory descriptor.

Both modes share scheduling, the depth limit, directory tokens, filesystem boundaries, error dispositions, cancellation, checkpoints, hard-link ownership and directory totals. There is no separate Swift fallback scanner. Portable mode has not yet been measured on real HFS+, exFAT, SMB, NFS or FUSE volumes.

- Each selected root stays on its own filesystem. `-x`/`--one-file-system` in the CLI is accepted but changes nothing. Symlinked directories and mount triggers are not followed.
- At most 32 roots remain after nesting normalization. More roots are refused before the scan starts; choose a common parent.
- Online-only means the item has the dataless flag. Dataless directories are not enumerated.
- Package and provider details are marked incomplete until refreshed during inspection. Actions always obtain fresh full metadata.

**Settings** selects automatic or 1–32 workers. Automatic mode permits up to eight. The bulk collector uses at most four metadata readers, because more readers reduced throughput in the measured workloads. Progress shows the effective count, and each session records both the limit and the readers. Running progress shows file/folder counts, allocated bytes found, elapsed time, recent item rate, collection errors and skipped filesystem boundaries.

## Index files

SQLite holds the catalog and analysis data and exposes native snapshots and older observations through one query layer. Schema-1/2 indexes migrate to schema 3. Rows from earlier collectors stay readable; no rows are migrated. To preserve an index, keep its SQLite catalog, WAL companions and adjacent `.scans` directory together.

The app keeps its index, configuration and operation journal in `~/Library/Application Support/Dirlume`. Use a persistent database outside the scanned roots for CLI work.

## Totals

- Running byte totals count observed path occurrences and are marked **provisional**. Finalization reconciles hard links and sums directories; completed totals count each hard-linked file once.
- File/folder scan counts remain path counts. The final unique file count is reported separately.
- Unknown measures and unreadable or skipped scopes stay explicit. Allocated size is not reclaimable space.
- Cancellation keeps collected observations, rolls back unfinished aggregation and leaves directory totals pending. Reports mark those totals as provisional.
- Folder totals and the folder map use unfiltered measured totals. The map shows the largest 200 children plus an "Other items" remainder. Filters do not change that scope. Unknown file measures stay unknown.

## Warnings and failed scans

A live scan can meet changing or deleted files, cloud scopes and inaccessible locations. These are marked and are never proof of absence. Completed scans with local warnings stay usable. **Scan details** lists up to 200 marked locations and separates collection, aggregation, index, final-save and recovery-checkpoint costs. `dirlume issues` lists the same locations.

Failed or cancelled scans, and roots that are wholly unavailable, preserve the previous usable scan. A failure to remove older cached results leaves the new completed scan available.

## Recovery checkpoints

- Checkpoints start at a 60-second interval and back off after expensive saves. Scans shorter than the interval write none.
- An append-only journal of checksummed frames saves new observations and earlier directory-error updates. It does not rewrite earlier records or rebuild browse indexes.
- A failed periodic checkpoint is reported separately and does not stop a healthy scan. A final durable snapshot is still required.
- Publishing a checkpoint briefly pauses metadata adoption without copying all observations.
- After process death, the next launch or scan recovers the latest verified commit as an **interrupted** scan; rescan to refresh it. An incomplete final frame can be ignored. A complete but corrupt or invalid frame prevents recovery. A checkpoint that fails validation is renamed `.rejected` and is not retried.
- Normal app quit cancels outstanding work and waits for recovery information to be saved. CLI scans treat SIGINT and SIGTERM as cancellation.

Large observation buffers spill to preallocated temporary files on local APFS. Bounded passes recycle mapped pages during collection, indexing and browsing. Sorting and index arrays still grow with the workload, so this is not a fixed RAM limit.

## Startup and saved scans

On first launch, choose Home or another location. Later launches refresh the last available local location once; a setting turns this off. Opening a folder explicitly overrides the remembered location. Unavailable locations offer a chooser and dated cached results. Cached results need a fresh scan before changes. After metadata collection, a cancellable bounded contextual analysis prepares suggestions. Duplicate hashing and repository inspection are always explicit.

**Saved scans & storage** controls retained results. New installations keep one usable completed scan, plus explicitly kept scans and unresolved recovery references. Existing retention preferences are honored. A successful refresh replaces the normal cached scan; an incomplete refresh preserves it. Completed action receipts keep their own reviewed manifest and remain restorable after the original scan is pruned. Deletion preserves identifier high-water marks and finishes interrupted file removal when the index is reopened.

## Protection assessment inputs

Protection assessment evaluates policies in batches of up to 256 entries per definition. A whole-root result requires an indexed root covered by the scan, a finalized and error-free scope, and fresh observed file and directory tokens. Destination attestations bind the definition revision, source roots and repository; older attestations must be recorded again. Inspector and background results are scoped to the active generation and configuration.
