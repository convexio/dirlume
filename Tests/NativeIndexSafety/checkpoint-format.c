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
#include <time.h>
#include <unistd.h>

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

#ifdef DL_CHECKPOINT_LEGACY_WRITER
// Baselines before incremental journals published whole recovery-only snapshots.
static void save_checkpoint(const char *destination, DLSnapshot *s) { assert(!dl_snapshot_checkpoint(destination, s)); }
#else
// The production recovery writer: one journal frame per checkpoint.
static void save_checkpoint(const char *destination, DLSnapshot *s) {
    DLJournal journal = {0};
    assert(!dl_journal_save(destination, s, &s->header.statistics, &journal));
    dl_journal_close(&journal);
}
#endif

#ifndef DL_CHECKPOINT_BENCHMARK_ONLY
// Earlier releases wrote version-1 recovery-only checkpoints (no browse indexes)
// that recovery must still promote. The writer was removed; recreate its layout.
static void write_v1_checkpoint(const char *path, DLSnapshot *s) {
    DLHeader h = s->header;
    h.magic = DL_CHECKPOINT_MAGIC;
    h.version = 1;
    h.record_size = sizeof(DLRecord);
    h.records_offset = (sizeof(DLHeader) + 63) & ~(uint64_t)63;
    h.names_offset = h.records_offset + h.count * sizeof(DLRecord);
    h.file_size = (h.names_offset + h.names_size + 3) & ~(uint64_t)3;
    memset(h.indexes_offset, 0, sizeof(h.indexes_offset));
    memset(h.digest, 0, sizeof(h.digest));
    unsigned char *bytes = calloc(1, (size_t)h.file_size);
    assert(bytes);
    memcpy(bytes + h.records_offset, s->records, (size_t)(h.count * sizeof(DLRecord)));
    memcpy(bytes + h.names_offset, s->names, (size_t)h.names_size);
    CC_SHA256_CTX digest;
    CC_SHA256_Init(&digest);
    CC_SHA256_Update(&digest, &h, (CC_LONG)offsetof(DLHeader, digest));
    CC_SHA256_Update(&digest, bytes + h.records_offset, (CC_LONG)(h.file_size - h.records_offset));
    CC_SHA256_Final(h.digest, &digest);
    memcpy(bytes, &h, sizeof(h));
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert(fd >= 0);
    assert(write(fd, bytes, (size_t)h.file_size) == (ssize_t)h.file_size);
    close(fd);
    free(bytes);
}
static void flip_byte(const char *path, off_t position) {
    int fd = open(path, O_RDWR);
    assert(fd >= 0);
    unsigned char byte;
    assert(pread(fd, &byte, 1, position) == 1);
    byte ^= 0x80;
    assert(pwrite(fd, &byte, 1, position) == 1);
    close(fd);
}
#endif

int main(int argc, char **argv) {
    assert(argc == 2 || argc == 3);
    size_t count = argc == 3 ? strtoul(argv[2], NULL, 10) : 10000;
    assert(count > 1 && count <= 12000000);
    DLSnapshot s = {0};
    s.records = calloc(count, sizeof(DLRecord));
    s.names = malloc(count * 32);
    assert(s.records && s.names);
    s.header.count = count;
    s.header.generation = 1;
    s.header.first_id = 1;
    s.header.roots_count = 1;
    s.header.statistics.entries = count;
    s.header.statistics.files = count - 1;
    s.header.statistics.directories = 1;
    for (size_t i = 0; i < count; i++) {
        DLRecord *r = &s.records[i];
        r->parent = i ? 0 : DL_NO_PARENT;
        r->kind = i ? DL_KIND_FILE : DL_KIND_DIR;
        r->owner = 1;
        r->depth = i ? 1 : 0;
        r->observed = 1;
        r->logical = (i * 7919) % 131072;
        r->allocated = (r->logical + 4095) & ~4095;
        r->data = r->logical;
        r->name_offset = s.header.names_size;
        int n = snprintf(s.names + r->name_offset, 32, i ? "file-%08zu" : "/owned-%08zu", count - i);
        r->name_length = (uint32_t)n;
        s.header.names_size += n + 1;
    }
    char destination[4096], checkpoint[4096];
    snprintf(destination, sizeof(destination), "%s/format.dls", argv[1]);
    snprintf(checkpoint, sizeof(checkpoint), "%s.checkpoint", destination);
    double start = now();
    save_checkpoint(destination, &s);
    double elapsed = now() - start;
    struct stat info;
    assert(!stat(checkpoint, &info));
    printf("{\"entries\":%zu,\"seconds\":%.9f,\"bytes\":%lld}\n", count, elapsed, (long long)info.st_size);
    if (argc == 3) {
        unlink(checkpoint);
        free(s.records);
        free(s.names);
        return 0;
    }
#ifndef DL_CHECKPOINT_BENCHMARK_ONLY
    DLStats stats;
    assert(dl_snapshot_statistics(checkpoint, 1, &stats) == EINVAL); // Recovery-only; never browse raw observations.
    assert(!dl_recover_checkpoint(destination, 1, &stats) && stats.entries == count && !stats.finalized);
    DLSnapshot recovered;
    assert(!dl_snapshot_open(destination, &recovered));
    assert(recovered.header.magic == DL_MAGIC && recovered.header.version == 2);
    // Legacy snapshots carry no root filesystem record; they were all local APFS.
    assert(!strcmp(dl_root_filesystem(&recovered, 0), "apfs"));
    dl_snapshot_close(&recovered);
    unlink(destination);
    // Legacy version-1 recovery-only checkpoints remain recoverable.
    write_v1_checkpoint(checkpoint, &s);
    assert(dl_snapshot_statistics(checkpoint, 1, &stats) == EINVAL);
    assert(!dl_recover_checkpoint(destination, 1, &stats) && stats.entries == count && !stats.finalized);
    assert(!dl_snapshot_open(destination, &recovered));
    assert(recovered.header.count == count && recovered.header.magic == DL_MAGIC);
    dl_snapshot_close(&recovered);
    assert(access(checkpoint, F_OK));
    unlink(destination);
    // A complete legacy next checkpoint with more observations wins over an older one.
    char next[4096];
    snprintf(next, sizeof(next), "%s.checkpoint-next", destination);
    s.header.count = count - 1;
    s.header.statistics.entries = count - 1;
    s.header.statistics.files = count - 2;
    write_v1_checkpoint(checkpoint, &s);
    s.header.count = count;
    s.header.statistics.entries = count;
    s.header.statistics.files = count - 1;
    write_v1_checkpoint(next, &s);
    assert(!dl_recover_checkpoint(destination, 1, &stats) && stats.entries == count);
    assert(access(checkpoint, F_OK) && access(next, F_OK));
    unlink(destination);
    // Legacy indexed provisional checkpoints remain recoverable.
    assert(!dl_build_indexes(&s));
    assert(!dl_snapshot_write(checkpoint, &s));
    dl_free_indexes(&s);
    assert(!dl_recover_checkpoint(destination, 1, &stats));
    unlink(destination);
    // Truncation and corruption never promote an unvalidated observation set,
    // for journals and for legacy version-1 checkpoints alike.
    for (int legacy = 0; legacy < 2; legacy++) {
        if (legacy)
            write_v1_checkpoint(checkpoint, &s);
        else
            save_checkpoint(destination, &s);
        assert(!stat(checkpoint, &info));
        assert(!truncate(checkpoint, info.st_size - 1));
        assert(dl_recover_checkpoint(destination, 1, &stats));
        assert(access(destination, F_OK));
        unlink(checkpoint);
        if (legacy)
            write_v1_checkpoint(checkpoint, &s);
        else
            save_checkpoint(destination, &s);
        assert(!stat(checkpoint, &info));
        flip_byte(checkpoint, info.st_size / 2);
        assert(dl_recover_checkpoint(destination, 1, &stats));
        assert(access(destination, F_OK));
        unlink(checkpoint);
    }
    free(s.records);
    free(s.names);
    puts("Recovery-only, legacy, truncation and corruption checks passed");
#endif
    return 0;
}
