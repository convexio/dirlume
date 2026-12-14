# SP-006 persistent index and native view findings

Status: Inconclusive for the full application and visible interaction charter; bounded index decisions resolved

Date: 2026-10-27

Charter: [Index and explorer scale](006-index-scale.md)

Decision: [Persistent index and bounded projections](../decisions/0007-index-scale.md)

## Outcome

The native workload completed one million and five million primary-generation entries without loading the full tree into presentation memory. Indexed 200-row projections, materialized aggregates, WAL read/write separation, coherent generation reads and cooperative SQL interruption have concrete local evidence.

The 512 MiB full-app and 100 ms visible-feedback gates are not closed. Separate native processes and hidden-window raster/layout probes do not measure the complete app, real input/display pacing or VoiceOver. Both native table implementations showed substantial offscreen outliers; this experiment does not declare a framework winner.

The retained verifier passes **60 correctness, boundary, hash and redaction checks**. These are investigation controls, not 60 complete product acceptance scenarios.

## Environment and reproducibility

| Dimension | Recorded setup |
| --- | --- |
| macOS | 27.0.1, build 26A434 |
| Hardware | arm64 Mac16,5; 128 GiB physical memory |
| Toolchain | Swift 6.4; optimized builds; arm64 macOS 27.0 target |
| SQLite | Apple system 3.54.0, with source ID retained in native reports |
| GRDB | Official 7.11.1, revision b83108d10f42680d78f23fe4d4d80fc88dab3212 |
| Storage | Local APFS |
| Native configuration | WAL, synchronous NORMAL, 32 MiB main cache, 8 MiB secondary-writer cache, mmap disabled, file-backed temp storage |
| Cache/load | Repeated warm queries on a shared development machine; no guaranteed disk-cold sample; unrelated background activity uncontrolled |

Run the [harness](../../spikes/sp006-index-scale/README.md):

~~~sh
python3 spikes/sp006-index-scale/run.py
python3 spikes/sp006-index-scale/verify.py
~~~

The [environment record](../../spikes/sp006-index-scale/evidence/environment.json) and [source/artifact manifest](../../spikes/sp006-index-scale/evidence/manifest.json) bind the final collection. The default final run completed normally and removed its temporary databases. No filesystem scan, content reads, user database or backup was involved.

Darwin getrusage reports ru_maxrss in bytes. RSS values below are each process's lifetime maximum, not combined app memory or a persistent heap plateau.

## Workload and measurement boundary

The primary generations have 10,000/50,000 directories and 990,000/4,950,000 regular-file entries. Fixtures include a 512-directory chain, a very wide file-only folder, 10% long Unicode names, repeated object identities, overlapping selected roots and mixed classification/policy/snapshot states.

Rows contain representative scalar metadata. They are not the complete normalized production schema, live scanner, all backup observations, hash caches, rule engine or million-node accessibility tree.

Each indexed query has a cache-relative first sample and 30 warm samples. Deliberately expensive SUM and OFFSET controls have only three warm samples; their empirical p95 is the largest of those three and is not a robust tail guarantee. Query plans are retained in each native report.

Initial bulk loading defers index construction. Its throughput is not online fully indexed scanner throughput. The later concurrent phase uses the existing indexes but inserts simpler names under one unpublished generation root. Production early-result publication and complete observation ingestion still need profiling.

## Native index observations

| Measure | One million entries | Five million entries |
| --- | --- | --- |
| Initial insertion | 5.91 s | 27.10 s |
| Index creation and ANALYZE | 16.96 s | 85.79 s |
| Aggregate construction/rollup | 2.54 s | 10.25 s |
| Native process peak RSS | 235.14 MiB | 204.08 MiB |
| Peak after insertion | 40.56 MiB | 40.58 MiB |
| Database after concurrent phase | 181.25 MiB | 899.63 MiB |
| CPU-bound SQL interruption elapsed | 130.94 ms | 168.35 ms |

The database-size observation includes 50,000 additional unpublished-generation rows. The GRDB marker/migration probe follows the native size measurement. Peak variation does not establish a universal upper bound; SQLite sort/temp/cache behavior and the shared workload differ by phase.

Native reports: [one million](../../spikes/sp006-index-scale/evidence/index-1000000.json), [five million](../../spikes/sp006-index-scale/evidence/index-5000000.json).

## Query and aggregation strategies

| Warm empirical p95 | One million | Five million |
| --- | --- | --- |
| Size-sorted folder page | 0.181 ms | 0.232 ms |
| Name-sorted folder page | 0.071 ms | 0.074 ms |
| Largest-file page | 0.132 ms | 11.069 ms |
| Supported combined filter page | 0.107 ms | 3.129 ms |
| Late keyset page | 0.118 ms | 0.147 ms |
| OFFSET 250,000 control | 5.491 ms | 5.440 ms |
| Materialized aggregate lookup | 0.006 ms | 0.006 ms |
| Covering wide-folder logical SUM | 201.195 ms | 813.231 ms |
| Noncovering kind-filtered SUM/count | 3,165.361 ms | 32,300.037 ms |

The SUM controls use the same file-only wide-folder scope as the materialized total; correctness checks establish comparable totals. The noncovering query needs row lookups for kind, while the covering query reads the size index. This distinction prevents attributing all scan cost to aggregation itself. A complete production index/filter matrix remains untested.

Even the covering aggregate touches many entries; the cached aggregate is a bounded lookup. Keep full scans/recursive rollups off an interaction path, publish explicit dirty/partial state and refresh on a worker.

Keyset continuation must match every sort direction. For logical descending and ID ascending, use the lower logical range plus greater IDs on equal logical values. A naive less-than row tuple has the wrong tie direction. The final probe includes an explicit repeated-key correctness control.

The recursive subtree control took 2.90 s and 24.60 s respectively. A small delta propagated correctly through a two-ancestor path; this does not establish worst-case 512-ancestor mutation cost.

Overlapping selection counts exceed normalized root counts as expected. This scale probe is not a complete dynamic hard-link attribution implementation; SP-002 defines that contract.

## Concurrency and cancellation

The writer committed 50 batches of 1,000 rows to a separate unpublished generation. Readers continued querying the original generation and observed the expected 200-row page and unchanged generation count.

At one million entries the reader collected 194 samples, p95 0.413 ms. At five million it collected only three samples, empirical p95 167.104 ms. That short overlap is useful correctness evidence but inadequate for a steady-state tail guarantee. Keep long-running mixed reader/writer/hashing observation loads in the complete-app gate.

Cancellation interrupted an intentionally expensive SQL statement through a progress handler at 1,000-op intervals. Its timer was scheduled for 50 ms; recorded elapsed time includes scheduler delay and processing until interruption. It does not measure user-event dispatch or promise cancellation of blocked filesystem/provider calls.

## GRDB feasibility

The pinned dependency compiled and executed against both generated indexes. Its bounded pool query returned 200 rows for 100 reads, migration succeeded, and a reader snapshot remained stable across a writer commit.

| GRDB component | One million | Five million |
| --- | --- | --- |
| Bounded read p95 | 0.113 ms | 0.101 ms |
| Migration | 0.284 ms | 0.263 ms |
| Process peak RSS | 10.34 MiB | 10.31 MiB |

These separately warmed adapter probes are not a controlled claim that GRDB is faster than direct SQLite. They do not benchmark GRDB ingestion, observation delivery, application actors or production migrations.

Reports: [one million](../../spikes/sp006-index-scale/evidence/grdb-1000000.json), [five million](../../spikes/sp006-index-scale/evidence/grdb-5000000.json).

## Bounded layout and native views

The binary treemap prototype uses at most 2,048 visible leaves, including an explicit remainder. Geometry checks establish bounds and total area. The recorded layout p95 was 0.034/0.053 ms; a headless linear hit-test loop was also exercised. Those microbenchmarks do not establish a rendered interaction budget.

The separate view process creates AppKit and SwiftUI tables with 200/2,000 model rows and a 2,000-rectangle canvas, attaches them to a hidden native window, and captures actual raster output. Its 15-sample table p95 is the maximum of a small sample and includes view reconstruction/setup.

| Offscreen table p95 | AppKit 200 | SwiftUI 200 | AppKit 2,000 | SwiftUI 2,000 |
| --- | --- | --- | --- | --- |
| Creation | 344.22 ms | 551.38 ms | 257.47 ms | 383.31 ms |
| Layout | 176.69 ms | 894.41 ms | 259.57 ms | 968.53 ms |
| Raster capture | 472.30 ms | 259.41 ms | 330.24 ms | 254.68 ms |

Uniform rectangle raster p95 was 62.28 ms for AppKit and 3.52 ms for SwiftUI Canvas. These are representative implementations, not pixel-identical controls or a production treemap. The view process peaked at 256.98 MiB. The [earlier build-overlap run](../../spikes/sp006-index-scale/evidence/views-build-overlap.json) also had substantial outliers.

Retained examples: [AppKit table](../../spikes/sp006-index-scale/evidence/table-appkit-200.png), [SwiftUI table](../../spikes/sp006-index-scale/evidence/table-swiftui-200.png), [AppKit tiles](../../spikes/sp006-index-scale/evidence/treemap-appkit.png), [SwiftUI tiles](../../spikes/sp006-index-scale/evidence/treemap-swiftui.png).

AppKit programmatic row selection succeeded. Hidden-view accessibility root child counts were nonzero for the scroll view and zero for the SwiftUI hosting root; neither result is a VoiceOver/task test. No visible window, real input sequence, scroll/resize task or display pacing was exercised.

## Budget interpretation

| Existing budget | Outcome |
| --- | --- |
| One million plus five million stress entries | Generated index workloads completed |
| Complete app at most 512 MiB at one million | Unverified; native index component below budget, separate view/pool peaks cannot establish app total |
| Indexed page p95 at most 200 ms | Measured supported warm page queries below target; broader query/observation/mixed workload remains open |
| Visible feedback p95 at most 100 ms | Unverified; offscreen outliers are a risk and cannot be converted into display acceptance |
| Stop scheduling within one second | CPU-bound SQL interruption component below one second; full scheduler and blocked-I/O cases unverified |

No budget was relaxed. Bound pages, caches, visible geometry and update delivery independently. Avoid reconstructing an entire view model on every ingest row; measure coalesced publication in the real app.

## Remaining continuation

1. Profile complete normalized schema, GRDB ingestion/observations and simultaneous scanner/hash/audit/UI work at both scales.
2. Maintain indexes during initial ingestion and measure early usable results, transaction sizing, checkpoint behavior and publication rate.
3. Run longer steady reader/writer overlap, different sort/filter combinations, worst-case deep invalidation, cache-restricted and controlled disk-cold cases.
4. Measure visible keyboard/pointer feedback, scrolling/resizing, stable selection beyond a loaded page and VoiceOver navigation. Fix row virtualization/focus behavior rather than relying on offscreen AX counts.
5. Select the production AppKit/SwiftUI table/treemap implementation from those measured tasks; the current experiment keeps that gate open.

## Specification amendments

- Preserve parent/generation/filter/order indexes and stable tie directions; use keyset pages rather than deep OFFSET.
- Materialize versioned directory aggregates and represent dirty/stale state while workers refresh them.
- Separate in-progress and published generations; snapshot readers must not mix old entries with new aggregate state.
- Bound SQLite reader/writer caches, DTO pages, treemap leaves and publication frequency separately.
- Keep native SQLite component results, GRDB adapter results and visible app/accessibility acceptance distinct.
- Retain the existing resource budgets and record their open full-app conditions.

## Primary references

[SQLite WAL](https://www.sqlite.org/wal.html) explains the reader/writer model and checkpoint constraints. [SQLite query planning](https://www.sqlite.org/queryplanner.html) explains index/order/covering tradeoffs. The measured plans and timings above are evidence for this fixture, not claims that every schema has the same cost.

The dependency is the [official pinned GRDB source](https://github.com/groue/GRDB.swift/tree/b83108d10f42680d78f23fe4d4d80fc88dab3212). Native APIs and RSS units were also checked against the installed SDK and getrusage manual.
