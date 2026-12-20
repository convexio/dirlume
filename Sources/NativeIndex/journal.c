// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define COMMIT_MAGIC UINT64_C(0x31544d43534c5244)
#define IO_CHUNK (4u * 1024 * 1024)

typedef struct {
    uint64_t magic, sequence, bytes, records_base, names_base, records_added, names_added, patches;
    DLHeader state;
    uint8_t previous[32];
} Frame;
typedef struct {
    uint64_t magic, sequence, bytes;
    uint8_t digest[32];
} Commit;

static int transfer(int fd, void *buffer, size_t length, uint64_t offset, int writing,
                    CC_SHA256_CTX *digest) {
    unsigned char *bytes = buffer;
    if (writing && digest)
        CC_SHA256_Update(digest, bytes, (CC_LONG)length);
    while (length) {
        ssize_t n =
            writing ? pwrite(fd, bytes, length, (off_t)offset) : pread(fd, bytes, length, (off_t)offset);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return n < 0 ? errno : EIO;
        if (!writing && digest)
            CC_SHA256_Update(digest, bytes, (CC_LONG)n);
        offset += (uint64_t)n;
        bytes += n;
        length -= (size_t)n;
    }
    return 0;
}
static int arena_transfer(int fd, DLSnapshot *s, int names, uint64_t start, uint64_t length,
                          uint64_t file_offset, int writing, CC_SHA256_CTX *digest) {
    DLArena *arena = names ? &s->name_arena : &s->record_arena;
    while (length) {
        size_t part = (size_t)(length > IO_CHUNK ? IO_CHUNK : length);
        char *bytes = names ? s->names : (char *)s->records;
        int error = transfer(fd, bytes + start, part, file_offset, writing, digest);
        if (error)
            return error;
        if (!writing && start + part > arena->used)
            arena->used = (size_t)(start + part);
        // Recycle only between transfers; no caller retains pointers into an old mapping.
        error = dl_snapshot_recycle(s, part);
        if (error)
            return error;
        start += part;
        file_offset += part;
        length -= part;
    }
    return 0;
}
static int open_journal(const char *destination, DLJournal *j) {
    int parent;
    const char *name;
    int error = dl_open_parent(destination, &parent, &name);
    if (error)
        return error;
    j->parent = parent + 1;
    if (asprintf(&j->next_name, "%s.checkpoint-next", name) < 0 ||
        asprintf(&j->checkpoint_name, "%s.checkpoint", name) < 0)
        return ENOMEM;
    int fd = openat(parent, j->next_name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0)
        return errno;
    j->descriptor = fd + 1;
    return 0;
}
static void note(DLJournal *j, DLJournalPatch patch) {
    // Records appended after the last frame carry their current state in the next one.
    if (j->error || patch.index >= j->records)
        return;
    if (j->patch_count == j->patch_capacity) {
        size_t capacity = j->patch_capacity ? j->patch_capacity * 2 : 64;
        if (capacity > SIZE_MAX / sizeof(DLJournalPatch)) {
            j->error = EOVERFLOW;
            return;
        }
        DLJournalPatch *patches = realloc(j->patches, capacity * sizeof(*patches));
        if (!patches) {
            j->error = ENOMEM;
            return;
        }
        j->patches = patches;
        j->patch_capacity = capacity;
    }
    j->patches[j->patch_count++] = patch;
}
void dl_journal_note(DLJournal *j, uint32_t index, uint32_t disposition, uint32_t error) {
    if (disposition)
        note(j, (DLJournalPatch){index, disposition, error, 0, 0});
}
void dl_journal_note_stat(DLJournal *j, uint32_t index, uint32_t links, int64_t size) {
    note(j, (DLJournalPatch){index, 0, 0, links, size});
}
static uint64_t patch_size(const Frame *f) {
    return f->state.version == 1 ? DL_JOURNAL_V1_PATCH : sizeof(DLJournalPatch);
}
static int frame_length(Frame *f) {
    uint64_t bytes = sizeof(Frame) + sizeof(Commit), added;
    if (__builtin_mul_overflow(f->records_added, (uint64_t)sizeof(DLRecord), &added) ||
        __builtin_add_overflow(bytes, added, &bytes) ||
        __builtin_add_overflow(bytes, f->names_added, &bytes) ||
        __builtin_mul_overflow(f->patches, patch_size(f), &added) ||
        __builtin_add_overflow(bytes, added, &bytes) || bytes > INT64_MAX)
        return EOVERFLOW;
    f->bytes = bytes;
    return 0;
}
int dl_journal_save(const char *destination, DLSnapshot *s, const DLStats *statistics, DLJournal *j) {
    if (j->error)
        return j->error;
    if (s->header.count < j->records || s->header.names_size < j->names || s->header.count > UINT32_MAX ||
        s->header.roots_count > DL_MAX_ROOTS || s->header.finalized || statistics->finalized ||
        statistics->cancelled || statistics->entries != s->header.count)
        return EINVAL;
    if (!j->descriptor) {
        int error = open_journal(destination, j);
        if (error)
            return j->error = error;
    }
    Frame frame = {0};
    frame.magic = DL_JOURNAL_MAGIC;
    frame.sequence = j->sequence + 1;
    frame.records_base = j->records;
    frame.names_base = j->names;
    frame.records_added = s->header.count - j->records;
    frame.names_added = s->header.names_size - j->names;
    frame.patches = j->patch_count;
    frame.state.magic = DL_JOURNAL_MAGIC;
    frame.state.version = 2; // v2 widened patches for directory fstat updates.
    frame.state.record_size = sizeof(DLRecord);
    frame.state.count = s->header.count;
    frame.state.names_size = s->header.names_size;
    frame.state.generation = s->header.generation;
    frame.state.first_id = s->header.first_id;
    frame.state.roots_count = s->header.roots_count;
    frame.state.statistics = *statistics;
    memcpy(frame.state.roots, s->header.roots, sizeof(frame.state.roots));
    memcpy(frame.previous, j->digest, sizeof(frame.previous));
    int error = frame_length(&frame);
    if (error || frame.bytes > INT64_MAX - j->length)
        return j->error = error ? error : EOVERFLOW;
    CC_SHA256_CTX digest;
    CC_SHA256_Init(&digest);
    int fd = j->descriptor - 1;
    uint64_t offset = j->length;
    error = transfer(fd, &frame, sizeof(frame), offset, 1, &digest);
    offset += sizeof(frame);
    if (!error)
        error = arena_transfer(fd, s, 0, j->records * sizeof(DLRecord),
                               frame.records_added * sizeof(DLRecord), offset, 1, &digest);
    offset += frame.records_added * sizeof(DLRecord);
    if (!error)
        error = arena_transfer(fd, s, 1, j->names, frame.names_added, offset, 1, &digest);
    offset += frame.names_added;
    for (size_t i = 0; !error && i < j->patch_count; i++) {
        error = transfer(fd, &j->patches[i], sizeof(DLJournalPatch), offset, 1, &digest);
        offset += sizeof(DLJournalPatch);
    }
    // Persist the payload before its commit footer. A full footer must never
    // acknowledge data whose ordered write has not completed.
    if (!error && fsync(fd))
        error = errno;
    Commit commit = {.magic = COMMIT_MAGIC, .sequence = frame.sequence, .bytes = frame.bytes};
    CC_SHA256_Update(&digest, &commit, (CC_LONG)offsetof(Commit, digest));
    CC_SHA256_Final(commit.digest, &digest);
    if (!error)
        error = transfer(fd, &commit, sizeof(commit), offset, 1, NULL);
    if (!error && fsync(fd))
        error = errno;
    if (!error && !j->sequence &&
        renameatx_np(j->parent - 1, j->next_name, j->parent - 1, j->checkpoint_name, RENAME_EXCL))
        error = errno;
    if (!error && !j->sequence && fsync(j->parent - 1))
        error = errno;
    if (error)
        return j->error = error;
    j->sequence = frame.sequence;
    j->records = s->header.count;
    j->names = s->header.names_size;
    j->length += frame.bytes;
    j->patch_count = 0;
    memcpy(j->digest, commit.digest, sizeof(j->digest));
    return 0;
}
void dl_journal_close(DLJournal *j) {
    if (j->descriptor)
        close(j->descriptor - 1);
    if (j->parent)
        close(j->parent - 1);
    free(j->next_name);
    free(j->checkpoint_name);
    free(j->patches);
    memset(j, 0, sizeof(*j));
}
void dl_journal_dispose(DLSnapshot *s) {
    dl_free_indexes(s);
    dl_arena_destroy(&s->record_arena);
    dl_arena_destroy(&s->name_arena);
    memset(s, 0, sizeof(*s));
}
int dl_journal_read(const char *path, int64_t generation, DLSnapshot *s) {
    memset(s, 0, sizeof(*s));
    int fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC);
    if (fd < 0)
        return errno;
    struct stat info;
    if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_size < 0) {
        close(fd);
        return EINVAL;
    }
    uint64_t length = (uint64_t)info.st_size, offset = 0, sequence = 0;
    uint8_t previous[32] = {0};
    int error = 0;
    while (offset < length) {
        // Only a short, physically incomplete last frame may be ignored. A
        // complete corrupt/reordered frame invalidates the journal, not its CRC.
        if (length - offset < sizeof(Frame))
            break;
        Frame frame;
        error = transfer(fd, &frame, sizeof(frame), offset, 0, NULL);
        if (error)
            break;
        uint64_t declared = frame.bytes;
        if (frame.magic != DL_JOURNAL_MAGIC || frame.sequence != sequence + 1 ||
            memcmp(previous, frame.previous, sizeof(previous)) || frame.state.magic != DL_JOURNAL_MAGIC ||
            (frame.state.version != 1 && frame.state.version != 2) || frame.state.record_size != sizeof(DLRecord) ||
            frame.state.generation != generation || frame.state.first_id < 1 ||
            frame.state.count > UINT32_MAX || frame.state.roots_count > DL_MAX_ROOTS ||
            frame.state.count > (uint64_t)(INT64_MAX - frame.state.first_id) ||
            frame.state.names_size > SIZE_MAX || frame.state.count > SIZE_MAX / sizeof(DLRecord) ||
            frame.state.finalized || frame.state.statistics.finalized || frame.state.statistics.cancelled ||
            frame.state.statistics.entries != frame.state.count || frame.records_base != s->header.count ||
            frame.names_base != s->header.names_size || frame.records_added > frame.state.count ||
            frame.names_added > frame.state.names_size ||
            frame.state.count - frame.records_added != frame.records_base ||
            frame.state.names_size - frame.names_added != frame.names_base ||
            (sequence && (frame.state.first_id != s->header.first_id || frame.state.version != s->header.version ||
                          frame.state.roots_count != s->header.roots_count ||
                          memcmp(frame.state.roots, s->header.roots, sizeof(frame.state.roots)))) ||
            frame_length(&frame) || declared != frame.bytes) {
            error = EINVAL;
            break;
        }
        if (frame.bytes > length - offset)
            break;
        error = dl_arena_reserve(&s->record_arena, (size_t)frame.state.count * sizeof(DLRecord), path);
        if (!error)
            error = dl_arena_reserve(&s->name_arena, (size_t)frame.state.names_size, path);
        s->records = s->record_arena.bytes;
        s->names = s->name_arena.bytes;
        if (error)
            break;
        CC_SHA256_CTX digest;
        CC_SHA256_Init(&digest);
        CC_SHA256_Update(&digest, &frame, sizeof(frame));
        uint64_t cursor = offset + sizeof(frame);
        error = arena_transfer(fd, s, 0, frame.records_base * sizeof(DLRecord),
                               frame.records_added * sizeof(DLRecord), cursor, 0, &digest);
        cursor += frame.records_added * sizeof(DLRecord);
        if (!error)
            error = arena_transfer(fd, s, 1, frame.names_base, frame.names_added, cursor, 0, &digest);
        cursor += frame.names_added;
        for (uint64_t i = 0; !error && i < frame.patches; i++) {
            DLJournalPatch patch = {0};
            error = transfer(fd, &patch, (size_t)patch_size(&frame), cursor, 0, &digest);
            cursor += patch_size(&frame);
            if (error)
                break;
            if (patch.index >= frame.records_base || patch.disposition > DL_ERROR_BUDGET ||
                patch.disposition == DL_SKIP_FILESYSTEM || s->records[patch.index].kind != DL_KIND_DIR ||
                (!patch.disposition && (frame.state.version == 1 || patch.error))) {
                error = EINVAL;
                break;
            }
            DLRecord *record = &s->records[patch.index];
            if (!patch.disposition) {
                record->links = patch.links;
                record->size = patch.size;
                continue;
            }
            record->disposition = patch.disposition;
            record->error = patch.error;
            record->unknown_count = 1;
        }
        Commit commit;
        if (!error)
            error = transfer(fd, &commit, sizeof(commit), cursor, 0, NULL);
        if (error)
            break;
        CC_SHA256_Update(&digest, &commit, (CC_LONG)offsetof(Commit, digest));
        uint8_t hash[32];
        CC_SHA256_Final(hash, &digest);
        if (commit.magic != COMMIT_MAGIC || commit.sequence != frame.sequence ||
            commit.bytes != frame.bytes || memcmp(hash, commit.digest, sizeof(hash))) {
            error = EINVAL;
            break;
        }
        s->header = frame.state;
        sequence = frame.sequence;
        offset += frame.bytes;
        memcpy(previous, hash, sizeof(previous));
    }
    close(fd);
    if (!error && (!sequence || !dl_records_valid(s, 0)))
        error = EINVAL;
    if (error)
        dl_journal_dispose(s);
    return error;
}
