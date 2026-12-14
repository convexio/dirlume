# SP-002 filesystem accounting and identity

Status: Inconclusive for the full charter; local APFS decisions resolved

Results: [Filesystem accounting and identity results](002-filesystem-semantics-results.md)

Timebox: 2 to 3 engineering days

## Decision to make

Choose metadata collection, size measures, identity/change tokens, scope boundaries and accounting rules that remain honest across macOS filesystem features.

## Questions

1. Which reported byte measures are stable/useful for ordinary, sparse, compressed, cloned and hard-linked files?
2. How should path totals and unique-object totals attribute hard links and overlapping roots?
3. Which identities and change tokens survive renames and detect replacement, volume remount and concurrent mutation?
4. Which metadata operations traverse links, trigger mounts or hydrate cloud placeholders?
5. Can Foundation enumeration meet the correctness/cost requirements, or is a lower-level scanner justified?

## Experiments

Create reproducible fixtures with ordinary/empty files, sparse regions, compression where available, APFS clones, hard links within/across selected roots, symlink cycles, package directories, case/Unicode names, inaccessible descendants and changing files.

On controlled volumes, compare Foundation resource values, POSIX metadata and a bulk-enumeration prototype. Use documented system tools as reference observations, explaining differing measurement semantics rather than assuming any one total is the reclaimable total.

Test an isolated snapshot retaining changed/deleted blocks where safe. Observe logical/allocated/free-space changes without claiming an exact per-file shared-block calculation.

Use a controlled cloud-provider fixture to test metadata-only enumeration and content-opening behavior. If cloud behavior cannot be tested, record the missing evidence and a conservative skip strategy; do not assert no hydration from ordinary local-file results.

Compare identity and change observations before/after rename, path replacement, delete/recreate, remount and concurrent writes. Measure basic enumeration syscall/read cost separately from classification/hashing.

## Required evidence

- Fixture generator/manifest and observations by filesystem/OS version.
- Exact definitions and limitations of every displayed byte total.
- Hard-link and overlapping-root attribution examples.
- Identity/change-token reliability matrix and invalidation rules.
- Symlink, package, mount-trigger, cloud and inaccessible-path behavior.
- Chosen enumeration strategy with measured cost and correctness tradeoffs.

## Completion criteria

The scanner's measurement, identity and boundary contracts are precise enough to implement and test. The UI can explain why analyzed totals differ from free-space changes. No unknown cloud or shared-block behavior is converted into a guaranteed result.

## Specification updates

Update architecture.md, domain-model.md, actions-and-safety.md, R-SCAN-001 through R-SCAN-005, AC-SCAN-001 through AC-SCAN-004, duplicate identity prerequisites and SP-004/SP-006/SP-007 inputs.
