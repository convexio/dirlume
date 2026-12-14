# Single native collector

Status: Accepted

Date: 2026-11-02

## Context

[Decision 0011](0011-native-scan-index.md) kept a conservative Swift collector for every scope the bulk APFS collector did not accept: non-APFS or non-local roots, roots whose parent could not prove they were not mount triggers, unavailable roots, more than 32 roots, and `preferNativeBulk: false`. That collector wrote one SQLite row per entry, aggregated totals and hard links in SQL and required legacy browse indexes and a UNION view. Two collectors meant two sets of error dispositions, hard-link rules, cancellation and recovery behavior, and only one of them had checkpoints.

## Decision

All new scans run the C collector and publish the same checksummed version-2 `.dls` snapshot. Each root selects an enumeration mode once:

- **Bulk:** local APFS directory roots use `getattrlistbulk`, unchanged.
- **Portable:** every other root, or every root when `preferNativeBulk` is false, uses `readdir` on the already opened, token-checked directory descriptor. Each entry is observed with `fstatat(AT_SYMLINK_NOFOLLOW)`; files add `getattrlistat` all-fork and data-fork measures with the same mask validation. Same-device subdirectories are checked with `getattrlistat(ATTR_DIR_MOUNTSTATUS)` and mount triggers are not entered.

Both modes share scheduling, the 128-level depth limit, before/after directory tokens, `st_dev` filesystem boundaries, non-enumeration of dataless directories, error dispositions, cancellation, journal checkpoints, deterministic hard-link ownership and directory totals. Symlinks are never followed. A root that cannot be observed is recorded with its error, so a partial scan still publishes a snapshot. Root mount triggers are detected through the parent's bulk listing on any filesystem, falling back to `getattrlist` on the root as the Swift observer did.

The snapshot root table's reserved word now records the root's filesystem type as an offset into the checksummed names region. Zero, which every earlier snapshot contains, means local APFS. The in-process SQLite row transport gains a `filesystem` field; neither change alters snapshot validation for existing files.

Existing indexes stay readable. `entries` rows from schema-1/2 collectors, catalog annotations that override native rows, the `scan_entries` view, and legacy insert/aggregate APIs remain for those rows and for the synthetic storage benchmark. No rows are migrated.

## Changed semantics

- More than 32 roots after nesting normalization are refused before a session starts; the root table is fixed-size. Choose a common parent instead.
- Package and provider details are refreshed on inspection, as for APFS since decision 0011. Online-only means `SF_DATALESS`; non-dataless iCloud items that are not current are no longer marked during collection.
- The Swift open-directory budget no longer applies: each worker holds one directory descriptor.
- Error text comes only from the native disposition table. Incomplete attributes read "Filesystem attributes incomplete".
- Volume UUIDs come from the root's `ATTR_VOL_UUID`.

## Related changes

Validated snapshot versions (device, inode, size, modification and change times) are remembered process-wide, so additional SQLite connections map a snapshot without rehashing it. Each connection keeps its own mapping because cursors replace mappings while reading. Identifier lookups cache snapshot header ranges until the directory's change token changes. Recovery reads each provisional artifact once. A checkpoint that fails validation is renamed `.rejected` and is not retried or counted again. Export snapshots use one read-only connection without DDL, permission changes or recovery. Both SQLite users build against the SDK header. The CLI cancels scans through `DispatchSourceSignal` on SIGINT and SIGTERM.

## Evidence

The C safety fixture scans one tree in both modes and compares every record's token, measures, ownership and dispositions, plus statistics and root filesystem. It covers resource forks, hard links, missing roots and checkpoint failure or cancellation in portable mode under AddressSanitizer/UBSan and ThreadSanitizer. Earlier `preferNativeBulk: false` tests now exercise the portable mode. On a warm 100,000-file local APFS fixture with four workers, the portable mode median is 0.106 s versus 0.051 s for bulk. The default CLI scan is unchanged: medians are 0.070 s before and 0.070 s after on the same fixture, and 0.024 s before and 0.023 s after for 20,000 files.

## Remaining work

Portable mode has not been measured on real HFS+, exFAT, SMB, NFS or FUSE volumes. Like the Swift observer, it looks up same-device directory names before testing their mount status. Forced-portable APFS entries report the bulk measurement-source label because the label is derived from the root filesystem.
