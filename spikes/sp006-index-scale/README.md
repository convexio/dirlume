# Index and bounded native view investigation

This experimental harness generates one million and five million SQLite entries. It does not create millions of disk files or scan user content.

Run from the repository root on macOS 27 with the Xcode Swift toolchain and Python 3:

~~~sh
python3 spikes/sp006-index-scale/run.py
python3 spikes/sp006-index-scale/verify.py
~~~

The runner builds native Swift/SQLite and offscreen AppKit/SwiftUI probes. It also fetches the official GRDB.swift revision b83108d10f42680d78f23fe4d4d80fc88dab3212, version 7.11.1, into the ignored work directory and compiles a separate release-mode adapter probe.

Generated databases live in a newly created temporary directory under .work and are removed after collection. The five million entry database can require roughly a gigabyte plus transient index/WAL space; reserve several gigabytes. First-time GRDB source/build caches also use ignored working storage. No existing database or backup is opened.

Select a smaller diagnostic dataset with --entries 1000000 or a separate output directory with --output. --skip-grdb and --skip-views leave those dimensions explicitly untested; the default runs both.

## Scope and samples

The representative row model contains parent IDs, original names, identity observations, logical/allocation values, change metadata and mixed derived state. It is not the complete normalized production schema or a live filesystem scanner.

Bounded indexed queries collect a first cache-relative sample and 30 warm samples. Deliberately slow covering/noncovering SUM and OFFSET controls collect only three warm samples; their empirical p95 is the maximum of that small set and is not a robust tail guarantee. A tied-key control checks the continuation direction against the declared sort.

The WAL test writes 50,000 entries to a separate unpublished generation while repeatedly reading the existing generation. The synthetic delta test updates one file and its short ancestor chain. Query cancellation uses a SQLite progress handler during CPU-bound SQL.

The view probe attaches views to a hidden native window and captures raster PNGs. It does not show a window, measure event-to-display time, exercise a real scroll/resize task or validate VoiceOver. The additional views-build-overlap.json record captures an earlier exploratory run with a dependency build in progress; the main views.json comes from the final runner.

## Evidence

The evidence directory contains native index reports/query plans for both scales, separate GRDB reports, offscreen view measurements/PNGs, environment/configuration and a source/artifact manifest. The verifier checks hashes, correctness controls and declared boundaries. Budget observations and untested gates are interpreted in the [result record](../../docs/spikes/006-index-scale-results.md).

No generated SQLite database is retained. Measurements are local and cache-relative on a shared development machine; background activity was not controlled.
