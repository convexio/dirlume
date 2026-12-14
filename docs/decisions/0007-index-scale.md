# Persistent index and bounded explorer projections

Status: Proposed from measured local workloads

Date: 2026-10-27

Evidence: [SP-006 investigation](../spikes/006-index-scale-results.md)

## Working decision

Keep SQLite and GRDB as the implementation direction. Use a single controlled writer and snapshot readers in WAL mode, explicit migrations, bounded connection caches, and bounded result pages. Retain original names and entry identifiers in the index rather than loading the whole filesystem tree into presentation memory.

Use indexes matching the actual query scope/filter/order and an explicit stable ID tie-breaker. Prefer keyset pages for deep navigation; a large OFFSET traverses skipped index entries. Do not put full subtree SUM or recursive traversal on an interaction path. Materialize directory aggregates by generation and read them directly.

A completed generation and an in-progress generation remain distinct. Apply bounded batches and coalesce publication to presentation; a writer commit does not mean every visible node should be rebuilt. A reader must use a coherent snapshot/version of entries and aggregates.

Propagate targeted invalidation to ancestors and expose dirty/partial state until the affected totals are refreshed. The small delta prototype does not validate every filesystem mutation or worst-case deep update.

Bound the treemap projection, retain an explained remainder for hidden descendants, and lay out/draw only visible nodes. A fast layout/hit-test routine is separate from frame presentation.

## What the measurements establish

Native indexed query and aggregation controls, pinned GRDB pool/migration/read-snapshot feasibility, local RSS/storage observations and native offscreen view costs are recorded in the result. GRDB was not used for the native bulk-ingestion benchmark, so those numbers are not a GRDB throughput result.

## Open presentation and resource gates

No AppKit/SwiftUI performance winner is declared from offscreen views. Keep both bounded prototypes; choose the production table/treemap implementation after visible input, scrolling/resize, update batching and VoiceOver work is measured.

The proposed 512 MiB budget applies to the complete app at one million entries. Separate native index, GRDB and view-process peaks cannot be summed or substituted for that measurement. Native query cancellation is not a guarantee about blocked filesystem/provider I/O.

The five million entry case is stress evidence, not proof that every sort/filter combination and normalized production observation table is covered. Full acceptance retains the original budgets.
