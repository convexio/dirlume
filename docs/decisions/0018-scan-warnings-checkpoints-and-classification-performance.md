# Scan warnings, checkpoints and classification performance

Status: Accepted

Date: 2026-10-28

## Context and diagnosis

The reported Home refresh was stored as completed, with 11,573,479 entries and finalized totals after approximately 178 seconds. Its 33 collection errors comprised 31 changed-directory observations, one disappeared directory and one skipped cloud directory. Two filesystem boundaries were counted separately. The UI nevertheless restored an older result because `usableCache` required zero errors. These observations are expected possibilities during a live scan; they do not mean the collector failed globally.

Periodic recovery checkpoints also paused every worker under the scan lock, rebuilt all browse indexes and rewrote the full observation set every five seconds. Checkpoint failure was assigned to the fatal collector error. Post-scan retention failure could independently enter the same fallback path as scan failure.

Initial classification sampling spent most samples constructing rows through the combined legacy/native SQLite view. A second sample after candidate filtering found the general glob matcher dominating nearest-project discovery: literal manifest names repeatedly incurred path splitting, recursion, string conversion and allocation.

## Decision

Treat completed finalized observations with local warnings as usable when the scan observed something below its selected roots. Keep marked uncertainty and missing/changed/cloud scopes visible. Wholly unavailable root-only results, cancelled/interrupted/failed scans and provisional totals retain the fallback behavior. Pruning old generations is post-scan maintenance: its failure cannot discard the completed result. Native action and protection checks continue to require fresh complete evidence independently of scan usability.

Add a bounded Scan details view and CLI `issues` inspection. Native issue filtering uses the record disposition rather than propagated ancestor unknown counts; legacy overrides retain their semantics. Include actual native phase timing, checkpoint count, bytes and elapsed checkpoint cost in optional session telemetry. Older session payloads remain readable.

Save recovery-only observation checkpoints at a default minimum interval of 60 seconds. Omit browse indexes and their sorting/allocation from periodic saves. Increase the next delay to at least 49 times the measured save cost, targeting approximately 2% periodic IO duty cycle without tightening the configured minimum. A failed periodic write disables further periodic saves and records a warning; collection and required final publication continue.

Recovery-only checkpoint v1 uses a distinct magic and retains bounded header/record/name validation, SHA-256, fsync and atomic publication. It cannot be opened as a browsable completed snapshot. Recovery validates it, builds browse indexes once, and exclusively publishes an interrupted provisional version-2 `.dls`. Legacy indexed checkpoints remain recoverable. Completed snapshot format and index schema are unchanged. A final publication failure still fails the scan. Process-interruption tests do not establish physical power-loss durability.

For classification, stream bounded ID/path pages and decode full entries only for potential roles. The prefilter is an over-approximation over supported artifact names and role bindings, never positive evidence. Fresh candidate tokens and existing context/signature rules remain mandatory. Skipped IDs still overwrite prior interpretation with unknown/empty findings. Use direct native walks only for generations without legacy overrides. Use exact lookup for literal manifest names, direct single-component wildcard matching where equivalent, and the existing bounded recursive matcher for path patterns. Do not cache stale owner/context evidence or borrow outer owners across a nearer incomplete/malformed boundary.

Expose `classify --profile` stage times on stderr. The summary separately counts candidates and skipped paths; `staleLocations` counts stale candidates. Unknown results, family filtering and dated-evidence refusal remain explicit.

## Evidence

The owned stable classification corpus requires identical positive evidence and persisted unknowns. The isolated million-observation checkpoint comparison measures durable save cost separately from filesystem enumeration and recovery indexing. [Retained verification](../implementation-evidence/verification-scan-robustness.json) records final interleaved medians, hashes, sanitizer/test results and owned UI renders.

A new authorized Home scan completed with 11,663,965 entries, finalized totals and 15 local warnings in 131.13 seconds. Two recovery checkpoints consumed 1.82 seconds and wrote 3.17 GB in total. The previous 178-second run and this run differ in live workload, cache and activity, so their elapsed times are observations rather than a controlled speed comparison. The new CLI peaked around 2.33 GiB RSS. Its dedicated test index is outside Home and does not replace the user's catalog.

The final saved-index classification pass took 10.39 seconds; the new Home index took 48.50 seconds. Both retained all positive path/rule sets from the immediately preceding passes (686 and 6,099 respectively). Live directory tokens changed between passes and remain separately counted. These are not host-wide recall, full-app responsiveness or reclaimable-space measurements. Final profiling still attributes most classification time to rule/context work; Home also spends meaningful time persisting explicit unknown results.

## Alternatives, limits and follow-up

Discarding warning-bearing scans was rejected because it hides useful current observations and mislabels normal live mutations as global failure. Suppressing warnings or retrying indefinitely was rejected because neither creates a coherent point-in-time filesystem view. Rebuilding full indexes at every autosave is unnecessary for crash recovery. Disabling all recovery was rejected in favor of less frequent, cheaper observations. A background writer would require immutable copies or a segmented append log to prevent races with reallocating/mutating buffers.

Checkpoints still rewrite observations while holding the append lock, and collector memory still grows with the number of entries. A future incremental checksummed journal or segmented/out-of-core collection could reduce remaining pause and memory costs; it requires separate corruption, cancellation, ID-allocation and recovery evidence. Classification can next investigate repeated context/signature work and batched unknown-result persistence without weakening freshness. Native focus/keyboard/VoiceOver, provider matrices, signed installation and full-application acceptance remain open.

[Decision 0019](0019-incremental-recovery-and-file-backed-observations.md) implements that storage follow-up and supersedes whole-observation checkpoint writes and heap-only large observation buffers. The measurements above retain their original implementation scope. Classification context/persistence and native release gates remain open.

This supersedes the checkpoint cadence/index-building behavior in [0012](0012-evidence-recovery-lifecycle.md) and error-free-only result eligibility in [0014](0014-current-scan-workflow.md). Relevant contracts are [classification rules](../classification-rules.md), [implementation status](../implementation-status.md) and [verification](../verification.md).
