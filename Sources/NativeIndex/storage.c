// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#define HEAP_LIMIT (64u * 1024 * 1024)
#define FILE_STEP (32u * 1024 * 1024)

static int temporary_file(const char *destination) {
    int parent;
    int error = dl_open_parent(destination, &parent, NULL);
    if (error) {
        errno = error;
        return -1;
    }
    int local = dl_filesystem(parent, NULL);
    if (local <= 0) {
        error = local < 0 ? errno : ENOTSUP;
        close(parent);
        errno = error;
        return -1;
    }
    char name[96];
    snprintf(name, sizeof(name), ".scan-work-%d-%08x.pending", getpid(), arc4random());
    int fd = openat(parent, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    error = errno;
    if (fd >= 0 && unlinkat(parent, name, 0)) {
        error = errno;
        close(fd);
        fd = -1;
    }
    close(parent);
    errno = error;
    return fd;
}

int dl_arena_reserve(DLArena *a, size_t minimum, const char *destination) {
    if (minimum <= a->capacity)
        return 0;
    size_t capacity = a->capacity ? a->capacity : 1024 * 1024;
    while (capacity < minimum) {
        if (capacity > SIZE_MAX / 2)
            return EOVERFLOW;
        capacity *= 2;
    }
    if (!a->heap_only && capacity > (a->heap_limit ? a->heap_limit : HEAP_LIMIT)) {
        if (minimum > INT64_MAX - FILE_STEP)
            return EOVERFLOW;
        capacity = (minimum + FILE_STEP - 1) / FILE_STEP * FILE_STEP;
        int fd = a->descriptor ? a->descriptor - 1 : temporary_file(destination);
        if (fd < 0) {
            int error = errno ? errno : ENOMEM;
            if (error == ENOTSUP || error == EOPNOTSUPP) {
                a->heap_only = 1;
                goto heap;
            }
            return error;
        }
        // Reserve real blocks before allowing mapped writes, so ENOSPC is a
        // returned allocation error rather than a later mapped-page SIGBUS.
        fstore_t store = {.fst_flags = F_ALLOCATEALL,
                          .fst_posmode = F_PEOFPOSMODE,
                          .fst_length = (off_t)(capacity - (a->descriptor ? a->capacity : 0))};
        int result;
        do {
            result = fcntl(fd, F_PREALLOCATE, &store);
        } while (result < 0 && errno == EINTR);
        if (result) {
            int error = errno;
            if (!a->descriptor)
                close(fd);
            if (!a->descriptor && (error == ENOTSUP || error == EOPNOTSUPP || error == EINVAL)) {
                a->heap_only = 1;
            } else
                return error;
        } else {
            do {
                result = ftruncate(fd, (off_t)capacity);
            } while (result < 0 && errno == EINTR);
            if (result) {
                int error = errno;
                if (!a->descriptor)
                    close(fd);
                return error;
            }
            void *bytes = mmap(NULL, capacity, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
            if (bytes == MAP_FAILED) {
                int error = errno;
                if (!a->descriptor)
                    close(fd);
                return error;
            }
            if (a->descriptor)
                munmap(a->bytes, a->capacity);
            else {
                if (a->used)
                    memcpy(bytes, a->bytes, a->used);
                free(a->bytes);
            }
            a->bytes = bytes;
            a->capacity = capacity;
            a->descriptor = fd + 1;
            return 0;
        }
    }
heap:;
    void *bytes = realloc(a->bytes, capacity);
    if (!bytes)
        return ENOMEM;
    a->bytes = bytes;
    a->capacity = capacity;
    return 0;
}

int dl_arena_recycle(DLArena *a) {
    if (!a->descriptor || !a->used)
        return 0;
    // No msync: the work file is unlinked, so durability is moot, and munmap of a
    // MAP_SHARED mapping keeps dirty pages in the file's page cache, where the
    // pager writes them back under pressure. Synchronous writeback here stalled
    // every collector holding the scan lock.
    // A fresh mapping drops this process's old resident pages without discarding
    // data. Allocate it first: a mapping failure leaves the old buffer usable.
    void *bytes = mmap(NULL, a->capacity, PROT_READ | PROT_WRITE, MAP_SHARED, a->descriptor - 1, 0);
    if (bytes == MAP_FAILED)
        return errno;
    munmap(a->bytes, a->capacity);
    a->bytes = bytes;
    return 0;
}

int dl_snapshot_recycle(DLSnapshot *s, uint64_t work) {
    s->recycle_work += work;
    if (s->recycle_work < FILE_STEP)
        return 0;
    s->recycle_work = 0;
    if (s->mapping && s->read_descriptor) {
        void *mapping = mmap(NULL, s->mapping_length, PROT_READ, MAP_PRIVATE, s->read_descriptor - 1, 0);
        if (mapping == MAP_FAILED)
            return errno;
        munmap(s->mapping, s->mapping_length);
        s->mapping = mapping;
        s->records = (DLRecord *)((char *)mapping + s->header.records_offset);
        s->names = (char *)mapping + s->header.names_offset;
        if (s->mapped_indexes)
            for (int i = 0; i < DL_ORDERS; i++)
                s->indexes[i] = (uint32_t *)((char *)mapping + s->header.indexes_offset[i]);
    }
    int error = dl_arena_recycle(&s->record_arena);
    if (!error)
        error = dl_arena_recycle(&s->name_arena);
    if (s->record_arena.descriptor)
        s->records = s->record_arena.bytes;
    if (s->name_arena.descriptor)
        s->names = s->name_arena.bytes;
    return error;
}

void dl_arena_destroy(DLArena *a) {
    if (a->descriptor) {
        munmap(a->bytes, a->capacity);
        close(a->descriptor - 1);
    } else
        free(a->bytes);
    memset(a, 0, sizeof(*a));
}
