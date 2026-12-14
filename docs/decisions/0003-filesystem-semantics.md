# Local APFS byte measures and identity

Status: Accepted for local APFS contracts; broader filesystem verification remains open

Date: 2026-10-27

Evidence: [SP-002 results](../spikes/002-filesystem-semantics-results.md)

## Context

The local fixture established that data-fork size differs from total size when a resource fork exists, clones can report full allocation despite shared storage, cached URL values can be stale, and opaque Foundation identifier bytes can change across remount. The full SP-002 charter remains inconclusive for providers, actual mount triggers, verified compression, snapshot retention and other filesystems.

## Decisions

1. Default explorer measures are all-fork logical bytes and reported all-fork allocation, with explicit availability/provenance. Retain data-fork logical length separately for integrations and staged duplicate grouping. Foundation total values may include metadata; retain their definition when used as a fallback instead of silently equating untested cases with native fork-only measures. Never label st_blocks as data-fork allocation or any observed measure as guaranteed reclaimable bytes.
2. Deduplicate overlapping selected paths before hard-link objects. Provide path and unique-object accounting. For an additive unique-object treemap, charge each object to a deterministic representative entry in the selected scope, and explain non-owning aliases. Clones remain separate objects with possible shared content.
3. Treat directory content totals as aggregation of declared descendant measures. Keep filesystem structural/unsupported metadata outside those totals or in separately explained buckets.
4. Use volume UUID/native file-ID observations as best-effort binding evidence, combined with a launch/mount validity boundary and fresh revalidation. Opaque Foundation identifiers are session comparisons, not universal persistent database keys. File content identifiers are not digests.
5. Require fresh metadata for action validation. Prefetched/cached URL values cannot establish current existence or identity. Include nanosecond change evidence; size and mtime alone are insufficient. Optional generation values have a defined scope and cannot alone validate resource-fork equality.
6. Preserve symlinks as entries without following them by default. Distinguish package presentation from recursive size collection. Record inaccessible descendants as partial, even when their parent entry is visible.
7. Investigate a bulk-first local APFS scanner with Foundation enrichment/fallback. The measured microbenchmark justifies that direction; the final complete-metadata/parser/scale implementation still needs SP-006 and production correctness checks.

## Alternatives and consequences

Using fileSize/st_size everywhere would omit resource-fork bytes from the explorer. Using st_blocks as data-only allocation would mislabel resource-fork storage. Treating every hard-link path as a unique physical object would inflate totals, while treating cloned objects as one file would conflate independently mutable content.

Opaque-ID persistence and cached-URL validation appear convenient but fail the measured remount/mutation examples. Fresh binding and multiple change signals increase metadata work, which the bulk-first candidate may reduce.

The native benchmark parser is experimental. Production must decode returned masks and object classes, validate record/name bounds and alignment, handle per-entry errors before interpreting fields, and retain unsupported values rather than manufacturing zeroes.

Cloud/provider hydration, verified compression, actual trigger/firmlink traversal, snapshot-retained allocation, other filesystem semantics and large-scale index/rendering are explicit remaining verification gates. Local APFS implementation may proceed within the resolved contracts without claiming those gates are closed.
