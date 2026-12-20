// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

static int progress(void *context, const DLStats *statistics, int stage, double elapsed, const char *const *paths,
                    size_t count) {
    (void)context;
    (void)statistics;
    (void)stage;
    (void)elapsed;
    (void)paths;
    (void)count;
    return 0;
}
static const DLRecord *find_path(const DLSnapshot *s, const char *path) {
    char candidate[DL_PATH_CAP];
    for (uint32_t i = 0; i < s->header.count; i++)
        if (dl_path(s, i, candidate, sizeof(candidate)) >= 0 && !strcmp(candidate, path))
            return &s->records[i];
    return NULL;
}
// Both enumeration modes must publish identical observations for one tree.
static void assert_same_observations(const char *bulk_path, const char *portable_path) {
    DLSnapshot bulk, portable;
    assert(!dl_snapshot_open(bulk_path, &bulk) && !dl_snapshot_open(portable_path, &portable));
    assert(bulk.header.count == portable.header.count);
    DLStats a = bulk.header.statistics, b = portable.header.statistics;
    assert(a.files == b.files && a.directories == b.directories && a.other == b.other && a.logical == b.logical &&
           a.allocated == b.allocated && a.data == b.data && a.errors == b.errors && a.unique_files == b.unique_files &&
           a.entries == b.entries && a.finalized && b.finalized);
    char path[DL_PATH_CAP];
    for (uint32_t i = 0; i < bulk.header.count; i++) {
        assert(dl_path(&bulk, i, path, sizeof(path)) >= 0);
        const DLRecord *x = &bulk.records[i], *y = find_path(&portable, path);
        assert(y);
        assert(x->device == y->device && x->inode == y->inode && x->mode == y->mode && x->links == y->links &&
               x->size == y->size && x->modified_sec == y->modified_sec && x->modified_nsec == y->modified_nsec &&
               x->changed_sec == y->changed_sec && x->changed_nsec == y->changed_nsec && x->flags == y->flags);
        assert(x->kind == y->kind && x->valid == y->valid && x->disposition == y->disposition &&
               x->logical == y->logical && x->allocated == y->allocated && x->data == y->data &&
               x->data_allocated == y->data_allocated && x->file_count == y->file_count &&
               x->unknown_count == y->unknown_count && x->depth == y->depth);
        // Hard-link ownership follows the smallest path in both modes.
        assert(x->owner == y->owner);
    }
    assert(!strcmp(dl_root_filesystem(&portable, 0), dl_root_filesystem(&bulk, 0)));
    dl_snapshot_close(&bulk);
    dl_snapshot_close(&portable);
}
static int count_rows(sqlite3 *database, const char *sql) {
    sqlite3_stmt *statement;
    assert(sqlite3_prepare_v2(database, sql, -1, &statement, NULL) == SQLITE_OK);
    int rows = 0, result;
    while ((result = sqlite3_step(statement)) == SQLITE_ROW)
        rows++;
    sqlite3_finalize(statement);
    return result == SQLITE_DONE ? rows : -1;
}
static uint32_t random_state = 1;
static uint32_t random_word(void) {
    random_state ^= random_state << 13;
    random_state ^= random_state >> 17;
    random_state ^= random_state << 5;
    return random_state;
}
static void create_file(const char *path, const char *contents) {
    int fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0600);
    assert(fd >= 0);
    size_t length = strlen(contents);
    assert(write(fd, contents, length) == (ssize_t)length);
    close(fd);
}

int main(int argc, char **argv) {
    assert(argc == 2);
    char root[DL_PATH_CAP], path[DL_PATH_CAP], target[DL_PATH_CAP];
    snprintf(root, sizeof(root), "%s/data", argv[1]);
    assert(!mkdir(root, 0700));
    snprintf(path, sizeof(path), "%s/first", root);
    create_file(path, "data");
    assert(!setxattr(path, "com.apple.ResourceFork", "resource", 8, 0, 0));
    snprintf(target, sizeof(target), "%s/alias", root);
    assert(!link(path, target));
    snprintf(path, sizeof(path), "%s/other", root);
    create_file(path, "unique content");
    snprintf(path, sizeof(path), "%s/sub", root);
    assert(!mkdir(path, 0700));
    snprintf(path, sizeof(path), "%s/sub/child", root);
    create_file(path, "child");

    struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT,
                               .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_DEVID |
                                             ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME |
                                             ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_FILEID,
                               .dirattr = ATTR_DIR_LINKCOUNT | ATTR_DIR_MOUNTSTATUS | ATTR_DIR_DATALENGTH,
                               .fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE |
                                           ATTR_FILE_DATALENGTH | ATTR_FILE_DATAALLOCSIZE};
    int fd = open(root, O_RDONLY | O_DIRECTORY);
    assert(fd >= 0);
    unsigned char original[262144], mutated[262144];
    int count = getattrlistbulk(fd, &request, original, sizeof(original), FSOPT_PACK_INVAL_ATTRS);
    close(fd);
    assert(count == 4);
    DLRecord records[2048];
    const char *names[2048];
    size_t lengths[2048];
    assert(dl_parse_bulk(original, sizeof(original), count, records, names, lengths, 2048) == count);
    size_t used = 0;
    for (int i = 0; i < count; i++) {
        uint32_t length;
        memcpy(&length, original + used, 4);
        used += length;
    }
    for (int i = 0; i < 20000; i++) {
        memcpy(mutated, original, used);
        size_t position = random_word() % used;
        mutated[position] ^= (unsigned char)(1u << (random_word() & 7));
        size_t capacity = i % 3 ? used : random_word() % (used + 1);
        int result = dl_parse_bulk(mutated, capacity, count, records, names, lengths, 2048);
        assert(result >= -1 && result <= count);
    }
    assert(dl_parse_bulk(NULL, 0, -1, records, names, lengths, 2048) == -1);

    const char *roots[] = {root};
    assert(dl_bulk_eligible(root));
    DLStats statistics;
    DLScanDiagnostics diagnostics;
    for (int workers = 1; workers <= 4; workers++) {
        snprintf(path, sizeof(path), "%s/%d.dls", argv[1], workers);
        assert(!dl_scan(roots, 1, path, workers, workers == 4 ? UINT32_MAX : (int64_t)(workers - 1) * 100 + 1, workers,
                        0, 0.15, 5, progress, NULL, &statistics, &diagnostics));
        assert(statistics.entries == 6 && statistics.files == 4 && statistics.unique_files == 3 &&
               statistics.finalized && diagnostics.bulk_roots == 1 && !diagnostics.portable_roots);
        DLSnapshot snapshot;
        assert(!dl_snapshot_open(path, &snapshot));
        // Recompute a valid checksum around an invalid record to exercise bounds,
        // not merely the checksum rejection path.
        DLSnapshot corrupt = {.header = snapshot.header};
        size_t bytes = snapshot.header.count * sizeof(DLRecord);
        corrupt.records = malloc(bytes);
        memcpy(corrupt.records, snapshot.records, bytes);
        corrupt.names = snapshot.names;
        for (int i = 0; i < DL_ORDERS; i++)
            corrupt.indexes[i] = snapshot.indexes[i];
        corrupt.records[1].name_offset = UINT64_MAX;
        snprintf(target, sizeof(target), "%s/corrupt-%d.invalid", argv[1], workers);
        assert(!dl_snapshot_write(target, &corrupt));
        DLSnapshot refused;
        assert(dl_snapshot_open(target, &refused) != 0);
        free(corrupt.records);
        dl_snapshot_close(&snapshot);
    }
    sqlite3 *database;
    assert(sqlite3_open(":memory:", &database) == SQLITE_OK);
    assert(dl_register(database, argv[1]) == SQLITE_OK);
    sqlite3_stmt *statement;
    assert(
        sqlite3_prepare_v2(
            database,
            "SELECT payload FROM dirlume_native WHERE generation=4 AND parent=4294967295 ORDER BY logical DESC,id ASC",
            -1, &statement, NULL) == SQLITE_OK);
    int rows = 0;
    while (sqlite3_step(statement) == SQLITE_ROW) {
        DLRow row;
        assert(dl_decode_row(sqlite3_column_blob(statement, 0), sqlite3_column_bytes(statement, 0), &row));
        assert(row.parent_id == UINT32_MAX);
        rows++;
    }
    assert(rows == 4);
    sqlite3_finalize(statement);
    assert(sqlite3_prepare_v2(database, "SELECT * FROM dirlume_native WHERE generation=1 AND kind=NULL", -1, &statement,
                              NULL) == SQLITE_OK);
    assert(sqlite3_step(statement) == SQLITE_DONE);
    sqlite3_finalize(statement);
    // A second connection reuses the process-wide validation of generation 4.
    uint64_t validations = dl_snapshot_validations();
    sqlite3 *second;
    assert(sqlite3_open(":memory:", &second) == SQLITE_OK && dl_register(second, argv[1]) == SQLITE_OK);
    assert(count_rows(second, "SELECT id FROM dirlume_native WHERE generation=4") == 6);
    assert(dl_snapshot_validations() == validations);
    // An identifier outside every snapshot misses from cached header ranges, and
    // a later publication into the directory invalidates those ranges.
    assert(count_rows(second, "SELECT id FROM dirlume_native WHERE id=1001") == 0);
    snprintf(path, sizeof(path), "%s/5.dls", argv[1]);
    assert(!dl_scan(roots, 1, path, 5, 1001, 2, DL_SCAN_PORTABLE, 0.15, 5, progress, NULL, &statistics,
                    &diagnostics));
    assert(diagnostics.portable_roots == 1 && !diagnostics.bulk_roots);
    assert(statistics.entries == 6 && statistics.files == 4 && statistics.unique_files == 3 && statistics.finalized);
    snprintf(target, sizeof(target), "%s/1.dls", argv[1]);
    assert_same_observations(target, path);
    assert(count_rows(second, "SELECT id FROM dirlume_native WHERE id=1001") == 1);
    assert(count_rows(second, "SELECT id FROM dirlume_native WHERE generation=5 AND filesystem='apfs'") == 6);
    sqlite3_close(second);
    // A changed file version is validated again, so corruption is still refused.
    snprintf(target, sizeof(target), "%s/4.dls", argv[1]);
    int corrupt = open(target, O_RDWR);
    assert(corrupt >= 0);
    struct stat info;
    assert(!fstat(corrupt, &info));
    unsigned char byte;
    assert(pread(corrupt, &byte, 1, info.st_size - 1) == 1);
    byte ^= 0x80;
    assert(pwrite(corrupt, &byte, 1, info.st_size - 1) == 1);
    close(corrupt);
    sqlite3 *third;
    assert(sqlite3_open(":memory:", &third) == SQLITE_OK && dl_register(third, argv[1]) == SQLITE_OK);
    assert(count_rows(third, "SELECT id FROM dirlume_native WHERE generation=4") == -1);
    sqlite3_close(third);
    // An unobservable root is recorded with its error; filesystem stays unknown.
    const char *partial[] = {root, "/nonexistent-dirlume-safety-root"};
    snprintf(path, sizeof(path), "%s/6.dls", argv[1]);
    assert(!dl_scan(partial, 2, path, 6, 2001, 1, DL_SCAN_PORTABLE, 0.15, 5, progress, NULL, &statistics,
                    &diagnostics));
    assert(statistics.entries == 7 && statistics.errors == 1 && statistics.finalized);
    DLSnapshot published;
    assert(!dl_snapshot_open(path, &published));
    assert(!strcmp(dl_root_filesystem(&published, 0), "apfs") && !dl_root_filesystem(&published, 1));
    assert(published.records[published.header.roots[1].record].disposition == DL_ERROR_POSIX);
    dl_snapshot_close(&published);
    assert(sqlite3_exec(database, "SELECT dirlume_forget(4)", NULL, NULL, NULL) == SQLITE_OK);
    assert(sqlite3_close(database) == SQLITE_OK);
    puts("Native safety: 20,000 malformed bulk buffers, checksummed corruption, 64-bit IDs, SQLite cursors, "
         "portable/bulk equivalence and shared validation passed");
    return 0;
}
