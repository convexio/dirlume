// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <CommonCrypto/CommonDigest.h>
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/resource.h>
#include <signal.h>
#include <unistd.h>

static void fill(DLSnapshot *s, uint32_t count, const char *destination) {
    uint64_t old = s->header.count;
    assert(!dl_arena_reserve(&s->record_arena, count * sizeof(DLRecord), destination));
    assert(!dl_arena_reserve(&s->name_arena, count * 32, destination));
    s->records = s->record_arena.bytes;
    s->names = s->name_arena.bytes;
    for (uint32_t i = (uint32_t)old; i < count; i++) {
        DLRecord r = {0};
        r.parent = i ? 0 : DL_NO_PARENT;
        r.depth = i ? 1 : 0;
        r.kind = i ? DL_KIND_FILE : DL_KIND_DIR;
        r.owner = 1;
        r.observed = 1;
        r.name_offset = s->header.names_size;
        r.name_length = (uint32_t)snprintf(s->names + r.name_offset, 32, i ? "file-%08u" : "/owned-%08u", i);
        s->header.names_size += r.name_length + 1;
        s->records[i] = r;
    }
    s->header.count = count;
    s->header.generation = 1;
    s->header.first_id = 1;
    s->header.roots_count = 1;
    s->header.statistics.entries = count;
    s->header.statistics.files = count - 1;
    s->header.statistics.directories = 1;
    s->record_arena.used = count * sizeof(DLRecord);
    s->name_arena.used = (size_t)s->header.names_size;
}
static void copy_file(const char *source, const char *destination) {
    int a = open(source, O_RDONLY), b = open(destination, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert(a >= 0 && b >= 0);
    unsigned char bytes[8192];
    ssize_t n;
    while ((n = read(a, bytes, sizeof(bytes))) > 0)
        assert(write(b, bytes, (size_t)n) == n);
    assert(n == 0);
    close(a);
    close(b);
}
static void remove_artifacts(const char *destination) {
    char path[4096];
    unlink(destination);
    snprintf(path, sizeof(path), "%s.checkpoint", destination);
    unlink(path);
    snprintf(path, sizeof(path), "%s.checkpoint-next", destination);
    unlink(path);
}
int main(int argc, char **argv) {
    assert(argc == 2 || (argc == 3 && !strcmp(argv[2], "--crash-large")));
    if (argc == 3) {
        char destination[4096];
        snprintf(destination, sizeof(destination), "%s/1.dls", argv[1]);
        DLSnapshot snapshot = {0};
        DLJournal journal = {0};
        fill(&snapshot, 450000, destination);
        assert(!dl_journal_save(destination, &snapshot, &snapshot.header.statistics, &journal));
        fill(&snapshot, 700000, destination);
        snapshot.records[0].disposition = DL_ERROR_CHANGED;
        snapshot.records[0].unknown_count = 1;
        snapshot.header.statistics.errors = 1;
        dl_journal_note(&journal, 0, DL_ERROR_CHANGED, 0);
        assert(!dl_journal_save(destination, &snapshot, &snapshot.header.statistics, &journal));
        _exit(77);
    }
    char destination[4096], checkpoint[4096], saved[4096];
    snprintf(destination, sizeof(destination), "%s/journal.dls", argv[1]);
    snprintf(checkpoint, sizeof(checkpoint), "%s.checkpoint", destination);
    snprintf(saved, sizeof(saved), "%s/journal.saved", argv[1]);
    DLSnapshot s = {0};
    DLJournal j = {0};
    DLStats statistics;
    fill(&s, 32, destination);
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    uint64_t first = j.length;
    fill(&s, 64, destination);
    s.records[0].disposition = DL_ERROR_CHANGED;
    s.records[0].unknown_count = 1;
    s.header.statistics.errors = 1;
    dl_journal_note(&j, 0, DL_ERROR_CHANGED, 0);
    // Enumeration's fstat of an already-journaled directory must survive recovery.
    s.records[0].links = 7;
    s.records[0].size = 4242;
    dl_journal_note_stat(&j, 0, 7, 4242);
    dl_journal_note_stat(&j, 40, 9, 9); // Not yet journaled: carried by the record itself.
    assert(j.patch_count == 2);
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    uint64_t second = j.length;
    s.records[0].disposition = DL_ERROR_POSIX;
    s.records[0].error = EACCES;
    dl_journal_note(&j, 0, DL_ERROR_POSIX, EACCES);
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    uint64_t third = j.length;
    // An error-only checkpoint adds a small frame, not another full observation set.
    assert(third - second < 4096 && second - first < first + 64);
    dl_journal_close(&j);
    copy_file(checkpoint, saved);
    DLSnapshot loaded;
    assert(!dl_journal_read(checkpoint, 1, &loaded));
    assert(loaded.header.count == 64 && loaded.header.statistics.errors == 1);
    assert(loaded.records[0].links == 7 && loaded.records[0].size == 4242);
    assert(!memcmp(s.records, loaded.records, 64 * sizeof(DLRecord)));
    assert(!memcmp(s.names, loaded.names, (size_t)s.header.names_size));
    dl_journal_dispose(&loaded);
    assert(dl_journal_read(checkpoint, 2, &loaded));
    // Every truncated portion of the third frame retains the second committed state.
    for (uint64_t cut = second; cut < third; cut += 11) {
        copy_file(saved, checkpoint);
        assert(!truncate(checkpoint, (off_t)cut));
        assert(!dl_journal_read(checkpoint, 1, &loaded));
        assert(loaded.header.count == 64 && loaded.records[0].disposition == DL_ERROR_CHANGED);
        dl_journal_dispose(&loaded);
    }
    // First-frame truncation has no committed prefix and cannot promote a scan.
    copy_file(saved, checkpoint);
    assert(!truncate(checkpoint, (off_t)(first - 1)));
    assert(dl_recover_checkpoint(destination, 1, &statistics));
    assert(access(destination, F_OK));
    // Full-frame corruption and changed frame ordering are rejected, even when an older prefix is valid.
    const uint64_t positions[] = {0, first + 8, first + 64, second - 1, third - 1};
    for (size_t i = 0; i < sizeof(positions) / sizeof(positions[0]); i++) {
        copy_file(saved, checkpoint);
        int fd = open(checkpoint, O_RDWR);
        assert(fd >= 0);
        unsigned char byte;
        assert(pread(fd, &byte, 1, (off_t)positions[i]) == 1);
        byte ^= 0x80;
        assert(pwrite(fd, &byte, 1, (off_t)positions[i]) == 1);
        close(fd);
        assert(dl_recover_checkpoint(destination, 1, &statistics));
        assert(access(destination, F_OK));
    }
    // Recovery also accepts a valid first commit left under the pre-publication name.
    remove_artifacts(destination);
    copy_file(saved, checkpoint);
    char next[4096];
    snprintf(next, sizeof(next), "%s.checkpoint-next", destination);
    assert(!rename(checkpoint, next));
    assert(!dl_recover_checkpoint(destination, 1, &statistics));
    assert(statistics.entries == 64 && statistics.errors == 1 && !statistics.finalized);
    assert(!dl_snapshot_open(destination, &loaded));
    assert(loaded.records[0].error == EACCES && loaded.header.magic == DL_MAGIC);
    dl_snapshot_close(&loaded);
    remove_artifacts(destination);
    // Fully checksummed but semantically invalid old-record patches must not be trusted.
    memset(&j, 0, sizeof(j));
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    dl_journal_note(&j, 1, DL_ERROR_CHANGED, 0); // A file cannot be a directory-enumeration patch.
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    dl_journal_close(&j);
    assert(dl_recover_checkpoint(destination, 1, &statistics));
    assert(access(destination, F_OK));
    remove_artifacts(destination);
    memset(&j, 0, sizeof(j));
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    dl_journal_note_stat(&j, 1, 2, 3); // Nor a directory fstat patch.
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    dl_journal_close(&j);
    assert(dl_recover_checkpoint(destination, 1, &statistics));
    assert(access(destination, F_OK));
    remove_artifacts(destination);
    // A valid checksum cannot establish a child name that traverses directories.
    memset(&j, 0, sizeof(j));
    memcpy(s.names + s.records[1].name_offset, "../", 3);
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    dl_journal_close(&j);
    assert(dl_recover_checkpoint(destination, 1, &statistics));
    assert(access(destination, F_OK));
    remove_artifacts(destination);
    // A second absolute root outside the declared root table is invalid too.
    memset(&j, 0, sizeof(j));
    s.records[1].parent = DL_NO_PARENT;
    s.records[1].depth = 0;
    s.names[s.records[1].name_offset] = '/';
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    dl_journal_close(&j);
    assert(dl_recover_checkpoint(destination, 1, &statistics));
    assert(access(destination, F_OK));
    remove_artifacts(destination);
    dl_journal_dispose(&s);
    // A file-size allocation failure must preserve the existing heap buffer;
    // no mapping may expose unreserved pages to a later SIGBUS.
    DLArena limited = {0};
    assert(!dl_arena_reserve(&limited, 4096, destination));
    limited.used = 4096;
    memcpy(limited.bytes, "retained", 9);
    struct rlimit previous_limit;
    assert(!getrlimit(RLIMIT_FSIZE, &previous_limit));
    struct rlimit low_limit = previous_limit;
    low_limit.rlim_cur = 65536;
    void (*previous_signal)(int) = signal(SIGXFSZ, SIG_IGN);
    assert(!setrlimit(RLIMIT_FSIZE, &low_limit));
    int allocation_error = dl_arena_reserve(&limited, 128 * 1024 * 1024, destination);
    assert(!setrlimit(RLIMIT_FSIZE, &previous_limit));
    signal(SIGXFSZ, previous_signal);
    assert(allocation_error && !limited.descriptor && !strcmp(limited.bytes, "retained"));
    dl_arena_destroy(&limited);
    // Exercise actual spill, growth/remapping, a delta frame and streamed validation/index output.
    memset(&s, 0, sizeof(s));
    memset(&j, 0, sizeof(j));
    fill(&s, 450000, destination);
    assert(s.record_arena.descriptor);
    int work_fd = s.record_arena.descriptor - 1;
    struct stat info;
    assert(!fstat(work_fd, &info) && info.st_nlink == 0);
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    fill(&s, 700000, destination);
    assert(!dl_journal_save(destination, &s, &s.header.statistics, &j));
    dl_journal_close(&j);
    assert(!dl_recover_checkpoint(destination, 1, &statistics));
    assert(statistics.entries == 700000);
    assert(!dl_snapshot_open(destination, &loaded));
    assert(loaded.header.count == 700000 && loaded.records[699999].name_length > 0);
    assert(!dl_snapshot_recycle(&loaded, 32 * 1024 * 1024));
    assert(loaded.records[699999].name_length == s.records[699999].name_length);
    dl_snapshot_close(&loaded);
    char query_directory[4096], query_snapshot[4096];
    snprintf(query_directory, sizeof(query_directory), "%s/journal-query", argv[1]);
    assert(!mkdir(query_directory, 0700));
    snprintf(query_snapshot, sizeof(query_snapshot), "%s/1.dls", query_directory);
    assert(!rename(destination, query_snapshot));
    sqlite3 *database;
    assert(sqlite3_open(":memory:", &database) == SQLITE_OK);
    assert(dl_register(database, query_directory) == SQLITE_OK);
    sqlite3_stmt *held, *walk;
    assert(sqlite3_prepare_v2(database, "SELECT display FROM dirlume_native WHERE generation=1 AND id=1", -1,
                              &held, NULL) == SQLITE_OK);
    assert(sqlite3_step(held) == SQLITE_ROW);
    const unsigned char *text = sqlite3_column_text(held, 0);
    char copied[128];
    snprintf(copied, sizeof(copied), "%s", text);
    assert(sqlite3_prepare_v2(database, "SELECT sum(id),count(*) FROM dirlume_native WHERE generation=1", -1,
                              &walk, NULL) == SQLITE_OK);
    assert(sqlite3_step(walk) == SQLITE_ROW && sqlite3_column_int64(walk, 1) == 700000);
    assert(sqlite3_column_int64(walk, 0) == INT64_C(700000) * 700001 / 2);
    assert(!strcmp((const char *)text, copied)); // Other cursors may recycle mappings, never SQLite values.
    sqlite3_finalize(walk);
    sqlite3_finalize(held);
    sqlite3_close(database);
    unlink(query_snapshot);
    assert(!rmdir(query_directory));
    dl_journal_dispose(&s);
    assert(fcntl(work_fd, F_GETFD) == -1 && errno == EBADF);
    remove_artifacts(destination);
    unlink(saved);
    puts("Incremental journal: deltas/patches, torn tails, corruption/order/generation rejection, staged "
         "recovery and file-backed growth passed");
    return 0;
}
