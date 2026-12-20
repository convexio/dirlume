// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#ifndef DIRLUME_NATIVE_INTERNAL_H
#define DIRLUME_NATIVE_INTERNAL_H
#include "dirlume_native.h"
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/types.h>

#define DL_MAGIC UINT64_C(0x324e4143534c5244)
#define DL_CHECKPOINT_MAGIC UINT64_C(0x31504b43534c5244)
#define DL_JOURNAL_MAGIC UINT64_C(0x314c4e4a534c5244)
#define DL_ROW_MAGIC UINT64_C(0x33574f524c524944) // Version 3 adds DLRow.filesystem.
#define DL_NO_PARENT UINT32_MAX
#define DL_ORDERS 7
#define DL_PATH_CAP 32768
// DLRoot.filesystem: zero in snapshots written before portable collection, all
// of which were local APFS. Otherwise one plus the offset of a NUL-terminated
// filesystem type name (empty when unknown) inside the checksummed names region.
#define DL_FILESYSTEM_LEGACY_APFS 0

typedef struct {
    uint8_t uuid[16];
    uint32_t record;
    uint32_t filesystem;
} DLRoot;
typedef struct {
    uint64_t magic;
    uint32_t version, record_size;
    uint64_t count, names_size, file_size;
    int64_t generation, first_id;
    uint64_t records_offset, names_offset, indexes_offset[DL_ORDERS];
    uint32_t roots_count, finalized;
    DLStats statistics;
    DLRoot roots[DL_MAX_ROOTS];
    uint8_t digest[32];
} DLHeader;

typedef struct {
    void *bytes;
    size_t capacity, used, heap_limit;
    int descriptor; // fd + 1; zero denotes heap storage.
    int heap_only;
} DLArena;

typedef struct {
    DLHeader header;
    DLRecord *records;
    char *names;
    uint32_t *indexes[DL_ORDERS];
    void *mapping;
    size_t mapping_length;
    int read_descriptor, mapped_indexes;
    DLArena record_arena, name_arena;
    uint64_t recycle_work;
} DLSnapshot;

// Journal v2 patch. Disposition zero is a directory fstat patch (links/size);
// v1 frames carried only the leading error fields.
typedef struct {
    uint32_t index, disposition, error, links;
    int64_t size;
} DLJournalPatch;
#define DL_JOURNAL_V1_PATCH 12
typedef struct {
    int descriptor, parent, error;
    char *next_name, *checkpoint_name;
    uint64_t records, names, sequence, length;
    uint8_t digest[32];
    DLJournalPatch *patches;
    size_t patch_count, patch_capacity;
} DLJournal;

static inline int64_t dl_total(const DLRecord *r, int measure) {
    if (r->kind != DL_KIND_DIR && (r->kind != DL_KIND_FILE || !r->owner))
        return 0;
    int64_t value = measure == 1 ? r->allocated : measure == 2 ? r->data : r->logical;
    return value >= 0 ? value : 0;
}

// Shared helpers (paths.c). Each returns zero or an errno value unless noted.
// dl_open_parent opens the directory containing path's last component without
// following any symlink; *name points into path.
int dl_open_parent(const char *path, int *parent, const char **name);
int dl_fsync_parent(const char *path);
// 1 for local APFS, 0 for any other filesystem, -1 when fstatfs fails (errno set).
// name, when supplied, receives the filesystem type name (DL_FILESYSTEM_NAME bytes).
int dl_filesystem(int fd, char *name);
void dl_free_indexes(DLSnapshot *snapshot);

int dl_path(const DLSnapshot *snapshot, uint32_t index, char *buffer, size_t capacity);
const char *dl_name(const DLSnapshot *snapshot, uint32_t index, size_t *length);
// Root filesystem type: "apfs" for legacy snapshots, NULL when unknown or invalid.
const char *dl_root_filesystem(const DLSnapshot *snapshot, uint32_t root);
int dl_snapshot_open(const char *path, DLSnapshot *snapshot);
// Reuses a process-wide validation result for an unchanged (dev, ino, size,
// mtime, ctime) file; each caller still owns a private mapping.
int dl_snapshot_open_cached(const char *path, DLSnapshot *snapshot);
uint64_t dl_snapshot_validations(void); // Full digest/record validations performed (tests).
void dl_snapshot_close(DLSnapshot *snapshot);
int dl_snapshot_write(const char *path, DLSnapshot *snapshot);
int dl_build_indexes(DLSnapshot *snapshot);
int dl_finalize(DLSnapshot *snapshot);
// lstat/getattrlist observer; directory is a descriptor or AT_FDCWD.
int dl_record_at(int directory, const char *path, DLRecord *record);
static inline int dl_record_from_stat(const char *path, DLRecord *record) {
    return dl_record_at(AT_FDCWD, path, record);
}
// ATTR_DIR_MOUNTSTATUS of a directory without following a final symlink.
int dl_mount_status_at(int directory, const char *path, uint32_t *status);
int dl_parse_bulk(const void *buffer, size_t capacity, int count, DLRecord *records, const char **names,
                  size_t *lengths, int limit);
int dl_arena_reserve(DLArena *arena, size_t minimum, const char *destination);
int dl_arena_recycle(DLArena *arena);
void dl_arena_destroy(DLArena *arena);
int dl_snapshot_recycle(DLSnapshot *snapshot, uint64_t work);
// Chunked page recycling for linear record passes (every 16384 records).
static inline int dl_recycle_records(DLSnapshot *s, uint64_t i) {
    return (i & 16383) == 0 ? dl_snapshot_recycle(s, 16384 * sizeof(DLRecord)) : 0;
}
int dl_records_valid(DLSnapshot *snapshot, int indexes);
void dl_journal_note(DLJournal *journal, uint32_t index, uint32_t disposition, uint32_t error);
void dl_journal_note_stat(DLJournal *journal, uint32_t index, uint32_t links, int64_t size);
int dl_journal_save(const char *destination, DLSnapshot *snapshot, const DLStats *statistics,
                    DLJournal *journal);
void dl_journal_close(DLJournal *journal);
int dl_journal_read(const char *path, int64_t generation, DLSnapshot *snapshot);
void dl_journal_dispose(DLSnapshot *snapshot);
#endif
