# SP-006 index and explorer scale

Status: Inconclusive for full-app and visible-interaction acceptance; bounded index findings resolved

Results: [Recorded measurements](006-index-scale-results.md)

Timebox: 2 engineering days

## Decision to make

Determine whether a persistent SQLite/GRDB index, bounded queries and bounded native views can support one million entries and a five million entry stress case within the proposed resource budgets.

## Questions and experiments

Generate database entries rather than millions of disk files. Include wide directories, a 512-level directory chain, long Unicode names, repeated object identities, overlapping selected roots, and mixed classification/policy/snapshot states.

Measure native Swift/SQLite insertion, indexes, directory rollups, direct and recursive aggregates, keyset and OFFSET paging, bounded filtered/largest-file queries, dirty-ancestor updates, concurrent WAL ingestion/readers, cooperative query cancellation, process RSS and database size.

Compile an official pinned GRDB dependency and test a bounded DatabasePool query, migration, and stable read snapshot across a writer commit. Keep those adapter measurements separate from raw SQLite ingestion.

Compare attached-but-hidden AppKit and SwiftUI tables/canvases and retain their raster output. Keep offscreen construction/layout/raster and programmatic selection distinct from visible input-to-display, display pacing, VoiceOver and realistic task acceptance.

## Required evidence and completion

Retain reproducible source, synthetic workload manifest, source/artifact hashes, query plans, timing sample counts, correctness controls, exact hardware/configuration and explicit measured/untested boundaries. Budgets stay unchanged unless evidence supports a recorded revision.

The full charter remains open where the entire app or visible accessibility workflow is not measured. A fast SQL query or headless geometry function cannot alone close AC-PERF-001 or AC-UX-001.

## Specification updates

Use the findings to refine architecture.md and domain-model.md pagination, aggregation, invalidation, generation publication and cache limits. Update performance evidence in verification.md and record the decision in 0007-index-scale.md.
