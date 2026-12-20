// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}
static void release(DLSnapshot *s) {
#ifdef FILE_BACKED
    dl_journal_dispose(s);
#else
    for (int i = 0; i < DL_ORDERS; i++) {
        int alias = 0;
        for (int k = 0; k < i; k++)
            if (s->indexes[i] == s->indexes[k])
                alias = 1;
        if (!alias)
            free(s->indexes[i]);
    }
    free(s->records);
    free(s->names);
    memset(s, 0, sizeof(*s));
#endif
}
int main(int argc, char **argv) {
    assert(argc == 3);
    uint32_t count = (uint32_t)strtoul(argv[2], NULL, 10);
    assert(count > 1 && count <= 12000000);
    DLSnapshot s = {0};
    size_t capacity = 0, names_capacity = 0;
#ifdef FILE_BACKED
    s.record_arena.heap_limit = 256u * 1024 * 1024;
#endif
    s.header.generation = 1;
    s.header.first_id = 1;
    s.header.roots_count = 1;
    double start = now();
    uint64_t journal_bytes = 0;
    int checkpoint_count = 0;
#ifdef FILE_BACKED
    DLJournal journal = {0};
#endif
    for (uint32_t base = 0; base < count;) {
        uint32_t end = base + 4096 < count ? base + 4096 : count;
#ifdef FILE_BACKED
        assert(!dl_arena_reserve(&s.record_arena, (size_t)end * sizeof(DLRecord), argv[1]));
        assert(!dl_arena_reserve(&s.name_arena, (size_t)end * 24, argv[1]));
        s.records = s.record_arena.bytes;
        s.names = s.name_arena.bytes;
#else
        if (end > capacity) {
            capacity = capacity ? capacity * 2 : 32768;
            while (capacity < end)
                capacity *= 2;
            s.records = realloc(s.records, capacity * sizeof(DLRecord));
            assert(s.records);
        }
        if ((size_t)end * 24 > names_capacity) {
            names_capacity = names_capacity ? names_capacity * 2 : 1048576;
            while (names_capacity < (size_t)end * 24)
                names_capacity *= 2;
            s.names = realloc(s.names, names_capacity);
            assert(s.names);
        }
#endif
        for (uint32_t i = base; i < end; i++) {
            DLRecord r = {0};
            r.parent = i ? 0 : DL_NO_PARENT;
            r.root = 0;
            r.depth = i ? 1 : 0;
            r.kind = i ? DL_KIND_FILE : DL_KIND_DIR;
            r.owner = 1;
            r.observed = 1;
            r.links = 1;
            r.inode = i + 1;
            r.device = 1;
            r.logical = i ? (i * UINT64_C(7919)) % 131072 : 0;
            r.data = r.logical;
            r.allocated = (r.logical + 4095) & ~INT64_C(4095);
            r.file_count = i != 0;
            if (i > 1 && i % 101 == 0) {
                DLRecord *previous = &s.records[i - 1];
                previous->links = 2;
                r.links = 2;
                r.inode = previous->inode;
                r.logical = previous->logical;
                r.data = previous->data;
                r.allocated = previous->allocated;
            }
            r.name_offset = s.header.names_size;
            r.name_length =
                (uint32_t)snprintf(s.names + r.name_offset, 24, i ? "file-%08u" : "/owned-%08u", count - i);
            s.header.names_size += r.name_length + 1;
            s.records[i] = r;
        }
        s.header.count = end;
        base = end;
#ifdef FILE_BACKED
        s.record_arena.used = (size_t)end * sizeof(DLRecord);
        s.name_arena.used = (size_t)s.header.names_size;
        assert(!dl_snapshot_recycle(&s, 4096 * (sizeof(DLRecord) + 24)));
#endif
        // Four increasing observation saves expose repeated-prefix IO costs.
        if (checkpoint_count < 4 && (uint64_t)end * 4 >= (uint64_t)count * (checkpoint_count + 1)) {
            DLStats stats = {0};
            stats.entries = end;
            stats.files = end - 1;
            stats.directories = 1;
#ifdef FILE_BACKED
            assert(!dl_journal_save(argv[1], &s, &stats, &journal));
            journal_bytes = journal.length;
#else
            s.header.statistics = stats;
            assert(!dl_snapshot_checkpoint(argv[1], &s));
            journal_bytes += s.header.file_size;
#endif
            checkpoint_count++;
        }
    }
    double collected = now();
#ifdef FILE_BACKED
    dl_journal_close(&journal);
#endif
    assert(!dl_finalize(&s));
    DLStats stats = {0};
    stats.entries = count;
    stats.files = count - 1;
    stats.directories = 1;
    stats.finalized = 1;
    for (uint32_t i = 1; i < count; i++) {
#ifdef FILE_BACKED
        if ((i & 16383) == 0)
            assert(!dl_snapshot_recycle(&s, 16384 * sizeof(DLRecord)));
#endif
        DLRecord *r = &s.records[i];
        if (!r->owner) {
            r->file_count = 0;
            continue;
        }
        stats.unique_files++;
        stats.logical += r->logical;
        stats.allocated += r->allocated;
        stats.data += r->data;
    }
    s.records[0].logical = (int64_t)stats.logical;
    s.records[0].allocated = (int64_t)stats.allocated;
    s.records[0].data = (int64_t)stats.data;
    s.records[0].file_count = stats.unique_files;
    s.header.statistics = stats;
    s.header.finalized = 1;
    assert(!dl_build_indexes(&s));
    assert(!dl_snapshot_write(argv[1], &s));
    double saved = now();
    release(&s);
    assert(!dl_snapshot_open(argv[1], &s));
    assert(s.header.count == count && s.header.statistics.finalized);
    printf("{\"entries\":%u,\"collectionAndCheckpointsSeconds\":%.6f,\"finalizationAndSaveSeconds\":%.6f,"
           "\"reopenSeconds\":%.6f,\"journalBytes\":%llu,\"checkpointCount\":%d}\n",
           count, collected - start, saved - collected, now() - saved, journal_bytes, checkpoint_count);
    dl_snapshot_close(&s);
    return 0;
}
