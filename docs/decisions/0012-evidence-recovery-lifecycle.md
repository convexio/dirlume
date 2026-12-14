# 0012: Evidence, recovery and scan lifecycle

Status: accepted within the tested local boundary, 2026-10-27. Supplements [0010](0010-production-implementation.md) and [0011](0011-native-scan-index.md).

## Context

The ncdu parity implementation exposed workflow gaps beyond collection speed: an interrupted namespace capture could lack a recorded result token; old analysis survived generation changes; a completed subfolder scan could qualify a larger important root. Native row path slices also retained nonzero Data indices, breaking parent traversal. Per-file policy processes, duplicated plan payloads, cumulative table pages and unlimited snapshots added avoidable costs.

## Decisions

- Paths own zero-based raw byte storage. Tests exercise parent traversal and real policy evaluation using decoded native rows.
- Generation/configuration changes clear derived evidence and invalidate queries, inspections and background completions. Plans require entries from their declared generation. Classification/recommendation caches include relevant configuration. Inspection refreshes context and checks selected-item freshness before describing current metadata comparison.
- Whole-root protection requires the root itself in a covering completed, finalized, error-free scan. Every observed directory token is checked, including the root after assessment, so unindexed descendants invalidate scope. Per-file freshness and independent destination evidence remain separate. Attestations bind definition revision, sources and repository. Policies are evaluated in bounded batches of 256 entries per definition; CLI audit writes are transactional batches.
- Journal format 2 stores one exclusively published immutable plan and compact digest-bound operation outcomes. Legacy embedded records remain readable and update lazily. New plans are bounded to 256 operations, 20,000 manifest entries overall, 10,000 per target and 16 MiB encoded. Journal mutation holds a process lease; registered recovery roots are collected once per execution rather than rereading history per target.
- Interrupted capture reconciliation can bind a missing result token only when the object matches the reviewed identity and the private anchored staging directory passes ownership/device/ancestor checks. Unknown replacements remain held with a reveal/manual-recovery path. Restore remains exclusive and validates opened parent/leaf bindings.
- Native scans checkpoint every five seconds by borrowing observation buffers under the collector lock, allocating temporary browse indexes and publishing a checksummed provisional snapshot atomically. This pauses metadata adoption instead of duplicating all records. Recovery validates generation, structure and checksum, publishes exclusively, and marks the scope interrupted. It never resumes collection automatically. Recovery runs before new identifier allocation, including in an already-open store after another process dies. Ordinary quit cancels and waits for durable outcomes; CLI scanning handles SIGTERM.
- Catalog schema 3 retains old observations, pins, deletion tombstones and identifier high-water marks. Deletion commits the catalog state before unlinking artifacts, releases local mappings, and finishes interrupted unlinking on reopen. Already-open WAL/native export snapshots remain readable. New installations keep ten recent generations; upgrading preserves history until configured. Pins, the active generation during pruning, and activity/recovery references are retained. Catalog compaction is explicit.
- Explorer paging retains one bounded page and cursor history. Folder navigation and paging have keyboard shortcuts. Parent percentages use unfiltered measured totals. Folder contents lead the inspector; implementation diagnostics are expandable. Unknown file measures and interrupted-scope notes remain explicit.

## Validation and boundaries

`WorkflowTests.swift` imports the application module; these are production model paths rather than a copied model. `StorageTests.swift` covers retention, mappings/WAL coherence, high-water marks, legacy compaction and interrupted deletion. Its crash fixture compiles the native collector with AddressSanitizer/UBSan, exits without cleanup immediately after publishing a checkpoint, then recovers through the real index store before another scan allocates IDs. The standalone native harness also exercises checkpoints under the selected sanitizer.

The full suite has 64 tests. Benchmark and sanitizer results are retained under [implementation evidence](../implementation-evidence/README.md). Process interruption is measured; power-loss durability, live-writer freezing, providers, signed/FDA behavior, full-app resource acceptance and human/VoiceOver task validation remain separate release gates. Checkpoints preserve observations through their last completed publication, not every item subsequently observed.

The checkpoint format/cadence and nonfatal periodic-save behavior are superseded by [decision 0018](0018-scan-warnings-checkpoints-and-classification-performance.md); completed snapshot validation and exclusive recovery publication remain in force.
