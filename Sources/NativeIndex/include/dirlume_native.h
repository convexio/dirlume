// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#ifndef DIRLUME_NATIVE_H
#define DIRLUME_NATIVE_H
#include <sqlite3.h>
#include <stddef.h>
#include <stdint.h>

// Fixed-width anonymous enums import into Swift as constants of the field type.
// DLRecord.kind
enum : uint8_t { DL_KIND_FILE = 1, DL_KIND_DIR = 2, DL_KIND_SYMLINK = 3, DL_KIND_OTHER = 4 };
// DLRecord.disposition: zero is an ordinary observation.
enum : uint32_t {
    DL_DISPOSITION_NONE = 0,
    DL_ERROR_POSIX = 1,
    DL_ERROR_CHANGED = 2,
    DL_ERROR_DEPTH = 3,
    DL_SKIP_FILESYSTEM = 4,
    DL_SKIP_CLOUD = 5,
    DL_SKIP_TRIGGER = 6,
    DL_ERROR_ATTRIBUTES = 7,
    DL_ERROR_BUDGET = 8,
};
// DLRecord.valid bits: the change token, then each mask-validated measure.
enum : uint32_t {
    DL_VALID_TOKEN = 1,
    DL_VALID_LOGICAL = 2,
    DL_VALID_ALLOCATED = 4,
    DL_VALID_DATA = 8,
    DL_VALID_DATA_ALLOCATED = 16,
};
// DLProgress stage argument.
enum : int {
    DL_STAGE_SCANNING = 0,
    DL_STAGE_HARD_LINKS = 1,
    DL_STAGE_TOTALS = 2,
    DL_STAGE_FINISHED = 3, // Reported by the Swift caller after publication.
    DL_STAGE_CHECKPOINT = 4,
    DL_STAGE_CHECKPOINT_SAVED = 5,
    DL_STAGE_CHECKPOINT_FAILED = 6,
};
// dl_scan flags. Without DL_SCAN_PORTABLE, local APFS roots use getattrlistbulk
// and every other root uses readdir + fstatat/getattrlistat.
enum : uint32_t { DL_SCAN_PORTABLE = 1 };
#define DL_MAX_ROOTS 32
#define DL_FILESYSTEM_NAME 16

// Versioned local arm64 scan format. It is never used as mutation authority.
typedef struct {
    uint64_t files, directories, other, logical, allocated, data;
    uint64_t errors, boundaries, cloud, unmeasured, unique_files, entries;
    uint32_t finalized, cancelled;
} DLStats;

typedef struct {
    uint64_t inode;
    int64_t device, size, modified_sec, changed_sec;
    int64_t logical, allocated, data, data_allocated;
    uint64_t file_count, unknown_count, name_offset;
    double observed;
    uint32_t parent, name_length, modified_nsec, changed_nsec, flags, links;
    uint32_t error, disposition, valid;
    uint16_t mode, depth, root;
    uint8_t kind, owner;
} DLRecord;

// In-process row transport between the SQLite module and Swift; never persisted.
typedef struct {
    uint64_t magic;
    int64_t id, generation, parent_id;
    DLRecord record;
    uint32_t path_length;
    char volume_uuid[37];
    char filesystem[DL_FILESYSTEM_NAME]; // Empty when unknown or across a boundary.
    // Raw path bytes immediately follow this struct.
} DLRow;

typedef int (*DLProgress)(void *context, const DLStats *stats, int stage, double elapsed, const char *const *paths,
                          size_t path_count);

// Separate from DLStats: the immutable version-2 snapshot layout is unchanged.
typedef struct {
    uint64_t checkpoint_count, checkpoint_bytes;
    double checkpoint_seconds, enumeration_seconds, aggregation_seconds, index_seconds, persistence_seconds;
    int checkpoint_error;
    uint32_t bulk_roots, portable_roots;
} DLScanDiagnostics;

// 1 when the default mode would enumerate this root with getattrlistbulk.
int dl_bulk_eligible(const char *root);
int dl_scan(const char *const *roots, size_t count, const char *destination, int64_t generation, int64_t first_id,
            int workers, uint32_t flags, double progress_interval, double checkpoint_interval, DLProgress progress,
            void *context, DLStats *result, DLScanDiagnostics *diagnostics);
int dl_recover_checkpoint(const char *destination, int64_t generation, DLStats *statistics);
int dl_snapshot_statistics(const char *path, int64_t generation, DLStats *statistics);
int dl_register(sqlite3 *connection, const char *snapshot_directory);
int64_t dl_last_id(const char *snapshot_directory);
int dl_decode_row(const void *bytes, size_t length, DLRow *row);
const char *dl_error_message(uint32_t disposition);

#endif
