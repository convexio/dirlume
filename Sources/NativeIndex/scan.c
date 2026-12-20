// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

// -t is an upper bound. Beyond four simultaneous bulk APFS readers, kernel
// contention outweighed parallelism in the retained 20k/100k measurements.
#define MAX_WORKERS 4
#define BATCH_BYTES 262144
#define BATCH_RECORDS 4096

typedef struct ScanContext ScanContext;
typedef struct {
    ScanContext *scan;
    int index;
    void *buffer; // Bulk attribute buffer, or packed names in portable mode.
    DLRecord *records;
    const char **names;
    size_t *lengths;
} Worker;
struct ScanContext {
    DLSnapshot snapshot;
    const char *destination;
    pthread_mutex_t lock;
    pthread_cond_t condition;
    uint32_t next_directory;
    int active, live, workers, created;
    _Atomic int error;
    _Atomic int cancelled;
    int roots_failed;
    char *paths[MAX_WORKERS];
    uint8_t portable[DL_MAX_ROOTS];
    DLStats observed;
    DLJournal journal;
    DLProgress progress;
    void *progress_context;
    double started, interval;
    pthread_t threads[MAX_WORKERS];
    Worker workers_state[MAX_WORKERS];
    DLScanDiagnostics timings;
};

static double monotonic_now(void) {
    struct timespec value;
    clock_gettime(CLOCK_MONOTONIC, &value);
    return (double)value.tv_sec + (double)value.tv_nsec / 1e9;
}
static double realtime_now(void) {
    struct timespec value;
    clock_gettime(CLOCK_REALTIME, &value);
    return (double)value.tv_sec + (double)value.tv_nsec / 1e9;
}

// Inspect the parent's underlying entry before opening a selected root. Bulk
// mount-status attributes identify triggers without following/mounting them
// (getattrlistbulk is available on every macOS filesystem). When the parent
// cannot be listed, ask the root itself, as the earlier conservative observer did.
// Returns 1 for a mount trigger, 0 otherwise.
static int root_is_trigger(const char *root) {
    char *copy = strdup(root);
    if (!copy)
        return 0;
    size_t length = strlen(copy);
    while (length > 1 && copy[length - 1] == '/')
        copy[--length] = 0;
    if (length == 1 && copy[0] == '/') {
        free(copy);
        return 0;
    }
    int fd, state = -1;
    const char *name;
    if (!dl_open_parent(copy, &fd, &name)) {
        size_t name_length = strlen(name);
        struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT,
                                   .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE,
                                   .dirattr = ATTR_DIR_MOUNTSTATUS};
        unsigned char *buffer = malloc(65536);
        while (buffer && state < 0) {
            int count = getattrlistbulk(fd, &request, buffer, 65536, FSOPT_PACK_INVAL_ATTRS);
            if (count <= 0)
                break;
            size_t offset = 0;
            for (int i = 0; i < count && state < 0; i++) {
                if (offset > 65536 - 36)
                    goto finish;
                uint32_t size, type;
                attribute_set_t returned;
                attrreference_t reference;
                memcpy(&size, buffer + offset, 4);
                memcpy(&returned, buffer + offset + 4, 20);
                memcpy(&reference, buffer + offset + 24, 8);
                memcpy(&type, buffer + offset + 32, 4);
                int64_t start = 24 + (int64_t)reference.attr_dataoffset;
                if (size < 36 || size > 65536 - offset || !(returned.commonattr & ATTR_CMN_NAME) || start < 36 ||
                    reference.attr_length < 2 || (uint64_t)start + reference.attr_length > size)
                    goto finish;
                if (name_length == reference.attr_length - 1 && !memcmp(buffer + offset + start, name, name_length)) {
                    state = 0;
                    if (type == 2 && size >= 40 && (returned.dirattr & ATTR_DIR_MOUNTSTATUS)) {
                        uint32_t status;
                        memcpy(&status, buffer + offset + 36, 4);
                        state = (status & DIR_MNTSTATUS_TRIGGER) != 0;
                    }
                }
                offset += size;
            }
        }
    finish:
        free(buffer);
        close(fd);
    }
    uint32_t status;
    if (state < 0)
        state = !dl_mount_status_at(AT_FDCWD, copy, &status) && (status & DIR_MNTSTATUS_TRIGGER);
    free(copy);
    return state == 1;
}

// A directory root opened without following symlinks reports its own volume;
// any other observed root lives on its parent's volume. Unobserved roots
// (errors, triggers) have no filesystem. Returns 1 for local APFS.
static int root_filesystem(const char *root, const DLRecord *r, char *name) {
    int fd = -1;
    if (!(r->valid & DL_VALID_TOKEN))
        return 0;
    if (r->kind == DL_KIND_DIR && !r->disposition)
        fd = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC);
    else if (dl_open_parent(root, &fd, NULL))
        fd = -1;
    if (fd < 0)
        return 0;
    int local = dl_filesystem(fd, name);
    close(fd);
    return local == 1;
}

int dl_bulk_eligible(const char *root) {
    if (root_is_trigger(root))
        return 0;
    int fd = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return 0;
    int local = dl_filesystem(fd, NULL);
    close(fd);
    return local == 1;
}

static int count_record(ScanContext *c, DLRecord *r) {
    DLStats *s = &c->observed;
    s->entries++;
    if (r->kind == DL_KIND_FILE) {
        s->files++;
        if (r->disposition != DL_SKIP_FILESYSTEM) {
            uint64_t logical = r->logical >= 0 ? (uint64_t)r->logical : 0;
            uint64_t allocated = r->allocated >= 0 ? (uint64_t)r->allocated : 0;
            uint64_t data = r->data >= 0 ? (uint64_t)r->data : 0;
            if (logical > INT64_MAX - s->logical || allocated > INT64_MAX - s->allocated || data > INT64_MAX - s->data)
                return EOVERFLOW;
            s->logical += logical;
            s->allocated += allocated;
            s->data += data;
            if (r->logical < 0 || r->allocated < 0)
                s->unmeasured++;
        }
    } else if (r->kind == DL_KIND_DIR)
        s->directories++;
    else
        s->other++;
    if (r->disposition == DL_SKIP_FILESYSTEM)
        s->boundaries++;
    else if (r->disposition)
        s->errors++;
    if (r->flags & SF_DATALESS)
        s->cloud++;
    if (r->kind == DL_KIND_DIR)
        r->logical = r->allocated = r->data = 0;
    r->file_count = r->kind == DL_KIND_FILE && r->disposition != DL_SKIP_FILESYSTEM;
    r->unknown_count = r->disposition != 0;
    if (r->disposition == DL_SKIP_FILESYSTEM)
        r->owner = 0;
    return 0;
}

// Caller holds the lock. Raw bytes in the names region outside any record name.
static int append_bytes(ScanContext *c, const char *bytes, size_t length, uint64_t *offset) {
    DLSnapshot *s = &c->snapshot;
    if (length > SIZE_MAX - s->header.names_size)
        return EOVERFLOW;
    s->name_arena.used = (size_t)s->header.names_size;
    int error = dl_arena_reserve(&s->name_arena, (size_t)s->header.names_size + length, c->destination);
    s->names = s->name_arena.bytes;
    if (error)
        return error;
    *offset = s->header.names_size;
    memcpy(s->names + s->header.names_size, bytes, length);
    s->header.names_size += length;
    s->name_arena.used = (size_t)s->header.names_size;
    return 0;
}

static int append_records(ScanContext *c, DLRecord *records, const char **names, const size_t *lengths, int count) {
    pthread_mutex_lock(&c->lock);
    DLSnapshot *s = &c->snapshot;
    int error = 0;
    size_t added_names = 0;
    for (int i = 0; i < count; i++) {
        if (lengths[i] > SIZE_MAX - added_names - 1) {
            error = EOVERFLOW;
            break;
        }
        added_names += lengths[i] + 1;
    }
    if (!error && ((uint64_t)count > UINT32_MAX - s->header.count || added_names > SIZE_MAX - s->header.names_size))
        error = EOVERFLOW;
    s->record_arena.used = (size_t)s->header.count * sizeof(DLRecord);
    s->name_arena.used = (size_t)s->header.names_size;
    if (!error)
        error = dl_arena_reserve(&s->record_arena, (size_t)(s->header.count + count) * sizeof(DLRecord),
                                 c->destination);
    if (!error)
        error = dl_arena_reserve(&s->name_arena, (size_t)s->header.names_size + added_names, c->destination);
    s->records = s->record_arena.bytes;
    s->names = s->name_arena.bytes;
    for (int i = 0; !error && i < count; i++) {
        DLRecord r = records[i];
        r.name_offset = s->header.names_size;
        r.name_length = (uint32_t)lengths[i];
        memcpy(s->names + s->header.names_size, names[i], lengths[i]);
        s->names[s->header.names_size + lengths[i]] = 0;
        s->header.names_size += lengths[i] + 1;
        error = count_record(c, &r);
        if (!error)
            s->records[s->header.count++] = r;
    }
    s->record_arena.used = (size_t)s->header.count * sizeof(DLRecord);
    s->name_arena.used = (size_t)s->header.names_size;
    if (!error)
        error = dl_snapshot_recycle(s, (uint64_t)count * sizeof(DLRecord) + added_names);
    if (error && !c->error)
        c->error = error;
    pthread_cond_broadcast(&c->condition);
    pthread_mutex_unlock(&c->lock);
    return error;
}

static void mark_error(ScanContext *c, uint32_t index, uint32_t disposition, uint32_t error) {
    pthread_mutex_lock(&c->lock);
    DLRecord *r = &c->snapshot.records[index];
    if (!r->disposition) {
        c->observed.errors++;
        r->unknown_count = 1;
    }
    r->disposition = disposition;
    r->error = error;
    dl_journal_note(&c->journal, index, disposition, error);
    pthread_mutex_unlock(&c->lock);
}

static int take_directory(Worker *w, uint32_t *index, DLRecord *record, char *path) {
    ScanContext *c = w->scan;
    pthread_mutex_lock(&c->lock);
    for (;;) {
        if (atomic_load_explicit(&c->cancelled, memory_order_relaxed) || c->error) {
            pthread_mutex_unlock(&c->lock);
            return 0;
        }
        while (c->next_directory < c->snapshot.header.count) {
            uint32_t i = c->next_directory++;
            DLRecord r = c->snapshot.records[i];
            if (r.kind != DL_KIND_DIR || r.disposition || !(r.valid & DL_VALID_TOKEN))
                continue;
            if (dl_path(&c->snapshot, i, path, DL_PATH_CAP) < 0) {
                c->error = EINVAL;
                break;
            }
            c->active++;
            *index = i;
            *record = r;
            free(c->paths[w->index]);
            c->paths[w->index] = strdup(path);
            pthread_mutex_unlock(&c->lock);
            return 1;
        }
        if (!c->active || c->error) {
            pthread_mutex_unlock(&c->lock);
            return 0;
        }
        pthread_cond_wait(&c->condition, &c->lock);
    }
}

static int stable_stat(const DLRecord *r, const struct stat *s) {
    return r->device == s->st_dev && r->inode == s->st_ino && r->mode == s->st_mode &&
           r->modified_sec == s->st_mtimespec.tv_sec && r->modified_nsec == s->st_mtimespec.tv_nsec &&
           r->changed_sec == s->st_ctimespec.tv_sec && r->changed_nsec == s->st_ctimespec.tv_nsec &&
           r->flags == s->st_flags && r->links == s->st_nlink;
}

// Scope rules shared by both enumeration modes: no other filesystem, no
// online-only directory content.
static void adopt(DLRecord *r, uint32_t index, const DLRecord *parent) {
    r->parent = index;
    r->depth = parent->depth + 1;
    r->root = parent->root;
    if ((r->valid & DL_VALID_TOKEN) && r->device != parent->device)
        r->disposition = DL_SKIP_FILESYSTEM;
    if (r->kind == DL_KIND_DIR && (r->flags & SF_DATALESS))
        r->disposition = DL_SKIP_CLOUD;
}

static void collect_bulk(Worker *w, uint32_t index, const DLRecord *parent, int fd) {
    ScanContext *c = w->scan;
    struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT,
                               .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_DEVID |
                                             ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME |
                                             ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_FILEID,
                               .dirattr = ATTR_DIR_LINKCOUNT | ATTR_DIR_MOUNTSTATUS | ATTR_DIR_DATALENGTH,
                               .fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE |
                                           ATTR_FILE_DATALENGTH | ATTR_FILE_DATAALLOCSIZE};
    while (!atomic_load_explicit(&c->cancelled, memory_order_relaxed) && !atomic_load(&c->error)) {
        int count = getattrlistbulk(fd, &request, w->buffer, BATCH_BYTES, FSOPT_PACK_INVAL_ATTRS);
        if (count < 0) {
            mark_error(c, index, DL_ERROR_POSIX, errno);
            break;
        }
        if (!count)
            break;
        int parsed = dl_parse_bulk(w->buffer, BATCH_BYTES, count, w->records, w->names, w->lengths, BATCH_RECORDS);
        if (parsed < 0) {
            mark_error(c, index, DL_ERROR_ATTRIBUTES, EINVAL);
            break;
        }
        for (int i = 0; i < parsed; i++) {
            DLRecord *r = &w->records[i];
            // Mount/firmlink bulk attributes describe the underlying object.
            // Resolve only these exceptional entries before applying -x.
            // dl_parse_bulk verified that each name is NUL-terminated in place.
            if (r->disposition == DL_SKIP_FILESYSTEM || r->disposition == DL_ERROR_ATTRIBUTES ||
                !(r->valid & DL_VALID_TOKEN) || (r->kind != DL_KIND_DIR && r->kind != DL_KIND_FILE))
                dl_record_at(fd, w->names[i], r);
            adopt(r, index, parent);
        }
        if (append_records(c, w->records, w->names, w->lengths, parsed))
            break;
    }
}

// readdir + fstatat/getattrlistat for every filesystem without a validated bulk
// path. Names are packed into the worker buffer until the batch is appended.
static void collect_portable(Worker *w, uint32_t index, const DLRecord *parent, int fd) {
    ScanContext *c = w->scan;
    int copy = dup(fd);
    DIR *dir = copy < 0 ? NULL : fdopendir(copy);
    if (!dir) {
        mark_error(c, index, DL_ERROR_POSIX, errno);
        if (copy >= 0)
            close(copy);
        return;
    }
    char *packed = w->buffer;
    size_t used = 0;
    int count = 0;
    while (!atomic_load_explicit(&c->cancelled, memory_order_relaxed) && !atomic_load(&c->error)) {
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (!entry) {
            if (errno)
                mark_error(c, index, DL_ERROR_POSIX, errno);
            break;
        }
        size_t length = entry->d_namlen;
        const char *name = entry->d_name;
        if ((length == 1 && name[0] == '.') || (length == 2 && name[0] == '.' && name[1] == '.'))
            continue;
        if (!length || memchr(name, '/', length) || memchr(name, 0, length)) {
            mark_error(c, index, DL_ERROR_ATTRIBUTES, EINVAL);
            continue;
        }
        if (count == BATCH_RECORDS || used + length + 1 > BATCH_BYTES) {
            if (append_records(c, w->records, w->names, w->lengths, count))
                break;
            count = 0;
            used = 0;
        }
        memcpy(packed + used, name, length);
        packed[used + length] = 0;
        DLRecord *r = &w->records[count];
        dl_record_at(fd, packed + used, r);
        // Same-device directories may still be automount triggers; never descend.
        uint32_t status;
        if (r->kind == DL_KIND_DIR && !r->disposition && r->device == parent->device &&
            !dl_mount_status_at(fd, packed + used, &status) && (status & DIR_MNTSTATUS_TRIGGER))
            r->disposition = DL_SKIP_TRIGGER;
        adopt(r, index, parent);
        w->names[count] = packed + used;
        w->lengths[count] = length;
        used += length + 1;
        count++;
    }
    if (count && !atomic_load(&c->error))
        append_records(c, w->records, w->names, w->lengths, count);
    closedir(dir);
}

static void enumerate(Worker *w, uint32_t index, DLRecord parent, const char *path) {
    ScanContext *c = w->scan;
    if (parent.depth >= 128) {
        mark_error(c, index, DL_ERROR_DEPTH, 0);
        return;
    }
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        mark_error(c, index, DL_ERROR_POSIX, errno);
        return;
    }
    struct stat before;
    if (fstat(fd, &before)) {
        close(fd);
        mark_error(c, index, DL_ERROR_POSIX, errno);
        return;
    }
    // ATTR_DIR_LINKCOUNT excludes synthetic '.'/'..' entries, unlike st_nlink.
    // Keep all other bulk preconditions, then capture the actual descriptor token.
    parent.links = before.st_nlink;
    if (!stable_stat(&parent, &before)) {
        close(fd);
        mark_error(c, index, DL_ERROR_CHANGED, 0);
        return;
    }
    parent.size = before.st_size;
    pthread_mutex_lock(&c->lock);
    c->snapshot.records[index].links = before.st_nlink;
    c->snapshot.records[index].size = before.st_size;
    // The record may already sit in a journal frame with its bulk values.
    dl_journal_note_stat(&c->journal, index, before.st_nlink, before.st_size);
    pthread_mutex_unlock(&c->lock);
    if (c->portable[parent.root])
        collect_portable(w, index, &parent, fd);
    else
        collect_bulk(w, index, &parent, fd);
    struct stat after;
    if (fstat(fd, &after) || !stable_stat(&parent, &after))
        mark_error(c, index, DL_ERROR_CHANGED, 0);
    close(fd);
}

static void *work(void *opaque) {
    Worker *w = opaque;
    ScanContext *c = w->scan;
    w->buffer = malloc(BATCH_BYTES);
    w->records = malloc(BATCH_RECORDS * sizeof(DLRecord));
    w->names = malloc(BATCH_RECORDS * sizeof(char *));
    w->lengths = malloc(BATCH_RECORDS * sizeof(size_t));
    if (!w->buffer || !w->records || !w->names || !w->lengths) {
        pthread_mutex_lock(&c->lock);
        c->error = ENOMEM;
        pthread_mutex_unlock(&c->lock);
    } else {
        uint32_t index;
        DLRecord record;
        char path[DL_PATH_CAP];
        while (take_directory(w, &index, &record, path)) {
            enumerate(w, index, record, path);
            pthread_mutex_lock(&c->lock);
            c->active--;
            free(c->paths[w->index]);
            c->paths[w->index] = NULL;
            pthread_cond_broadcast(&c->condition);
            pthread_mutex_unlock(&c->lock);
        }
    }
    free(w->buffer);
    free(w->records);
    free(w->names);
    free(w->lengths);
    pthread_mutex_lock(&c->lock);
    c->live--;
    pthread_cond_broadcast(&c->condition);
    pthread_mutex_unlock(&c->lock);
    return NULL;
}

static int report(ScanContext *c, int stage) {
    if (!c->progress)
        return atomic_load(&c->cancelled);
    char *paths[MAX_WORKERS];
    size_t count = 0;
    DLStats stats;
    pthread_mutex_lock(&c->lock);
    stats = c->observed;
    for (int i = 0; i < c->workers; i++)
        if (c->paths[i]) {
            paths[count] = strdup(c->paths[i]);
            if (paths[count])
                count++;
        }
    pthread_mutex_unlock(&c->lock);
    int cancelled = c->progress(c->progress_context, &stats, stage, monotonic_now() - c->started,
                                (const char *const *)paths, count);
    for (size_t i = 0; i < count; i++)
        free(paths[i]);
    if (cancelled) {
        atomic_store(&c->cancelled, 1);
        pthread_mutex_lock(&c->lock);
        pthread_cond_broadcast(&c->condition);
        pthread_mutex_unlock(&c->lock);
    }
    return atomic_load(&c->cancelled);
}

// Publishes statistics only on success; rollback restores partially summed records.
static int sum_totals(ScanContext *c) {
    DLSnapshot *s = &c->snapshot;
    DLStats totals = c->observed;
    totals.logical = totals.allocated = totals.data = totals.unique_files = 0;
    for (uint32_t i = 0; i < s->header.count; i++) {
        int error = dl_recycle_records(s, i);
        if (error)
            return error;
        DLRecord *r = &s->records[i];
        if (!r->owner)
            r->file_count = 0;
    }
    for (uint64_t i = s->header.count; i > 0; i--) {
        int error = dl_recycle_records(s, i);
        if (error)
            return error;
        DLRecord *r = &s->records[i - 1];
        if (r->parent == DL_NO_PARENT) {
            totals.logical += dl_total(r, 0);
            totals.allocated += dl_total(r, 1);
            totals.data += dl_total(r, 2);
            totals.unique_files += r->file_count;
        } else {
            if (r->parent >= i - 1)
                return EINVAL;
            DLRecord *p = &s->records[r->parent];
            if (__builtin_add_overflow(p->logical, dl_total(r, 0), &p->logical) ||
                __builtin_add_overflow(p->allocated, dl_total(r, 1), &p->allocated) ||
                __builtin_add_overflow(p->data, dl_total(r, 2), &p->data))
                return EOVERFLOW;
            p->file_count += r->file_count;
            p->unknown_count += r->unknown_count;
        }
    }
    totals.finalized = 1;
    c->observed = totals;
    s->header.finalized = 1;
    return 0;
}

// Root records, their volume identity and per-root enumeration mode. A root
// that cannot be observed is still recorded with its error disposition.
static void setup_roots(ScanContext *c, const char *const *roots, size_t count, uint32_t flags) {
    for (size_t i = 0; i < count; i++) {
        DLRecord r;
        char filesystem[DL_FILESYSTEM_NAME] = "";
        if (root_is_trigger(roots[i])) {
            memset(&r, 0, sizeof(r));
            r.logical = r.allocated = r.data = r.data_allocated = -1;
            r.owner = 1;
            r.kind = DL_KIND_DIR;
            r.mode = S_IFDIR;
            r.parent = DL_NO_PARENT;
            r.observed = realtime_now();
            r.disposition = DL_SKIP_TRIGGER;
        } else {
            dl_record_from_stat(roots[i], &r);
            if (r.kind == DL_KIND_DIR && (r.flags & SF_DATALESS))
                r.disposition = DL_SKIP_CLOUD;
        }
        r.root = (uint16_t)i;
        int bulk = root_filesystem(roots[i], &r, filesystem) && !(flags & DL_SCAN_PORTABLE);
        c->portable[i] = !bulk;
        if (r.kind == DL_KIND_DIR && !r.disposition) {
            if (bulk)
                c->timings.bulk_roots++;
            else
                c->timings.portable_roots++;
        }
        DLRoot *root = &c->snapshot.header.roots[i];
        if (r.disposition != DL_SKIP_TRIGGER) {
            struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT,
                                       .commonattr = ATTR_CMN_RETURNED_ATTRS,
                                       .volattr = ATTR_VOL_INFO | ATTR_VOL_UUID};
            uint8_t values[64];
            if (!getattrlist(roots[i], &request, values, sizeof(values), FSOPT_NOFOLLOW)) {
                uint32_t size;
                attribute_set_t returned;
                memcpy(&size, values, 4);
                memcpy(&returned, values + 4, 20);
                if (size >= 40 && size <= sizeof(values) && (returned.volattr & ATTR_VOL_UUID))
                    memcpy(root->uuid, values + 24, 16);
            }
        }
        uint64_t offset;
        pthread_mutex_lock(&c->lock);
        int error = append_bytes(c, filesystem, strlen(filesystem) + 1, &offset);
        if (error && !c->error)
            c->error = error;
        pthread_mutex_unlock(&c->lock);
        root->filesystem = (uint32_t)offset + 1;
        root->record = (uint32_t)c->snapshot.header.count;
        const char *name = roots[i];
        size_t length = strlen(name);
        if (error || append_records(c, &r, &name, &length, 1)) {
            c->roots_failed = 1;
            break;
        }
    }
}

static void start_workers(ScanContext *c) {
    for (int i = 0; !c->error && i < c->workers; i++) {
        c->workers_state[i] = (Worker){.scan = c, .index = i};
        pthread_mutex_lock(&c->lock);
        c->live++;
        pthread_mutex_unlock(&c->lock);
        int error = pthread_create(&c->threads[i], NULL, work, &c->workers_state[i]);
        if (error) {
            pthread_mutex_lock(&c->lock);
            c->live--;
            c->error = error;
            pthread_cond_broadcast(&c->condition);
            pthread_mutex_unlock(&c->lock);
            break;
        }
        c->created++;
    }
}

// Caller holds the lock; it is released around progress callbacks.
static void report_unlocked(ScanContext *c, int stage) {
    pthread_mutex_unlock(&c->lock);
    report(c, stage);
    pthread_mutex_lock(&c->lock);
}

// Wakes for progress and recovery checkpoints until every worker has exited.
static void monitor(ScanContext *c, double checkpoint_interval) {
    double last_report = monotonic_now();
    double last_checkpoint = last_report;
    double checkpoint_delay = checkpoint_interval;
    pthread_mutex_lock(&c->lock);
    while (c->live) {
        struct timespec deadline;
        clock_gettime(CLOCK_REALTIME, &deadline);
        deadline.tv_nsec += 150000000;
        if (deadline.tv_nsec >= 1000000000) {
            deadline.tv_sec++;
            deadline.tv_nsec -= 1000000000;
        }
        pthread_cond_timedwait(&c->condition, &c->lock, &deadline);
        if (monotonic_now() - last_report >= c->interval) {
            report_unlocked(c, DL_STAGE_SCANNING);
            last_report = monotonic_now();
        }
        if (checkpoint_interval > 0 && c->journal.error) {
            c->timings.checkpoint_error = c->journal.error;
            checkpoint_interval = 0;
            report_unlocked(c, DL_STAGE_CHECKPOINT_FAILED);
        }
        if (checkpoint_interval > 0 && monotonic_now() - last_checkpoint >= checkpoint_delay &&
            !atomic_load(&c->cancelled) && !c->error) {
            report_unlocked(c, DL_STAGE_CHECKPOINT);
            if (!atomic_load(&c->cancelled)) {
                // Borrow append buffers briefly for a recovery-only observation file.
                // Sorting/index allocation is deferred until actual crash recovery.
                double checkpoint_started = monotonic_now();
                uint64_t previous_length = c->journal.length;
                int checkpoint_error = dl_journal_save(c->destination, &c->snapshot, &c->observed, &c->journal);
                double cost = monotonic_now() - checkpoint_started;
                c->timings.checkpoint_seconds += cost;
                // Keep periodic recovery IO near 2% of scan time. Never tighten
                // the requested minimum, including forced checkpoints in tests.
                checkpoint_delay = cost * 49 > checkpoint_interval ? cost * 49 : checkpoint_interval;
                if (checkpoint_error) {
                    c->timings.checkpoint_error = checkpoint_error;
                    checkpoint_interval = 0; // Preserve the last durable checkpoint; do not repeat failed IO.
                    report_unlocked(c, DL_STAGE_CHECKPOINT_FAILED);
                } else {
                    c->timings.checkpoint_count++;
                    c->timings.checkpoint_bytes += c->journal.length - previous_length;
                    report_unlocked(c, DL_STAGE_CHECKPOINT_SAVED);
                }
            }
            last_checkpoint = monotonic_now();
        }
    }
    pthread_mutex_unlock(&c->lock);
    for (int i = 0; i < c->created; i++)
        pthread_join(c->threads[i], NULL);
    if (!c->timings.checkpoint_error && c->journal.error) {
        c->timings.checkpoint_error = c->journal.error;
        report(c, DL_STAGE_CHECKPOINT_FAILED);
    }
}

// Hard links, totals, browse indexes and publication. Returns the scan result.
static int finish(ScanContext *c) {
    double enumerated = monotonic_now();
    if (!c->error && !report(c, DL_STAGE_HARD_LINKS))
        c->error = dl_finalize(&c->snapshot);
    if (!c->error && !report(c, DL_STAGE_TOTALS))
        c->error = sum_totals(c);
    if (atomic_load(&c->cancelled) || c->error) {
        // Roll back deduplication before publishing a partial observation set.
        for (uint64_t i = 0; i < c->snapshot.header.count; i++) {
            int error = dl_recycle_records(&c->snapshot, i);
            if (error && !c->error)
                c->error = error;
            DLRecord *r = &c->snapshot.records[i];
            r->owner = r->disposition != DL_SKIP_FILESYSTEM;
            // Undo sum_totals: an unfinalized snapshot carries count_record's
            // per-record values, never half-summed directory totals.
            if (r->kind == DL_KIND_DIR)
                r->logical = r->allocated = r->data = 0;
            r->file_count = r->kind == DL_KIND_FILE && r->disposition != DL_SKIP_FILESYSTEM;
            r->unknown_count = r->disposition != 0;
        }
        c->observed.cancelled = atomic_load(&c->cancelled);
        c->observed.finalized = 0;
        c->snapshot.header.finalized = 0;
    }
    double aggregated = monotonic_now();
    // A missing root record would publish a .dls that never validates, and its
    // presence would also block recovery; fail without publishing instead.
    int persistence_error = c->roots_failed ? 0 : dl_build_indexes(&c->snapshot);
    double indexed = monotonic_now();
    c->snapshot.header.statistics = c->observed;
    if (!persistence_error && !c->roots_failed)
        persistence_error = dl_snapshot_write(c->destination, &c->snapshot);
    double persisted = monotonic_now();
    DLScanDiagnostics *t = &c->timings;
    t->enumeration_seconds = enumerated - c->started;
    t->aggregation_seconds = aggregated - enumerated;
    t->index_seconds = indexed - aggregated;
    t->persistence_seconds = persisted - indexed;
    const char *profile = getenv("DIRLUME_SCAN_PROFILE");
    if (profile && !strcmp(profile, "1")) {
        fprintf(stderr, "native profile: enumeration=%.6f aggregation=%.6f indexes=%.6f persistence=%.6f total=%.6f\n",
                t->enumeration_seconds, t->aggregation_seconds, t->index_seconds, t->persistence_seconds,
                persisted - c->started);
        fprintf(stderr, "checkpoint profile: count=%llu seconds=%.6f bytes=%llu error=%d\n", t->checkpoint_count,
                t->checkpoint_seconds, t->checkpoint_bytes, t->checkpoint_error);
    }
    return persistence_error ? persistence_error : c->error;
}

int dl_scan(const char *const *roots, size_t count, const char *destination, int64_t generation, int64_t first_id,
            int workers, uint32_t flags, double progress_interval, double checkpoint_interval, DLProgress progress,
            void *context, DLStats *result, DLScanDiagnostics *diagnostics) {
    if (!count || count > DL_MAX_ROOTS || workers < 1 || workers > 32 || (flags & ~(uint32_t)DL_SCAN_PORTABLE))
        return EINVAL;
    ScanContext *c = calloc(1, sizeof(*c));
    if (!c)
        return ENOMEM;
    // Keep ordinary sub-million scans on the existing fast heap path. Larger
    // observations spill before record storage can grow without limit.
    c->snapshot.record_arena.heap_limit = 256u * 1024 * 1024;
    pthread_mutex_init(&c->lock, NULL);
    pthread_cond_init(&c->condition, NULL);
    c->destination = destination;
    c->started = monotonic_now();
    c->progress = progress;
    c->progress_context = context;
    c->workers = workers > MAX_WORKERS ? MAX_WORKERS : workers;
    c->interval = progress_interval;
    c->snapshot.header.generation = generation;
    c->snapshot.header.first_id = first_id;
    c->snapshot.header.roots_count = (uint32_t)count;
    setup_roots(c, roots, count, flags);
    report(c, DL_STAGE_SCANNING);
    start_workers(c);
    monitor(c, checkpoint_interval);
    int error = finish(c);
    if (diagnostics)
        *diagnostics = c->timings;
    *result = c->observed;
    dl_free_indexes(&c->snapshot);
    dl_journal_close(&c->journal);
    dl_arena_destroy(&c->snapshot.record_arena);
    dl_arena_destroy(&c->snapshot.name_arena);
    for (int i = 0; i < MAX_WORKERS; i++)
        free(c->paths[i]);
    pthread_cond_destroy(&c->condition);
    pthread_mutex_destroy(&c->lock);
    free(c);
    return error;
}
