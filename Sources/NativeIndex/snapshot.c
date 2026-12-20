// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <CommonCrypto/CommonDigest.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>

const char *dl_name(const DLSnapshot *s, uint32_t index, size_t *length) {
    const DLRecord *r = &s->records[index];
    if (r->name_offset > s->header.names_size || r->name_length > s->header.names_size - r->name_offset)
        return NULL;
    const char *name = s->names + r->name_offset;
    *length = r->name_length;
    if (r->parent == DL_NO_PARENT) {
        for (size_t i = *length; i > 0; i--)
            if (name[i - 1] == '/') {
                if (i != *length) {
                    name += i;
                    *length -= i;
                }
                break;
            }
    }
    return name;
}

int dl_path(const DLSnapshot *s, uint32_t index, char *buffer, size_t capacity) {
    uint32_t chain[129];
    size_t count = 0, length = 0;
    while (1) {
        if (index >= s->header.count || count == 129)
            return -1;
        chain[count++] = index;
        uint32_t parent = s->records[index].parent;
        if (parent == DL_NO_PARENT)
            break;
        if (parent >= index)
            return -1;
        index = parent;
    }
    while (count) {
        const DLRecord *r = &s->records[chain[--count]];
        if (r->name_offset > s->header.names_size || r->name_length > s->header.names_size - r->name_offset)
            return -1;
        if (length && buffer[length - 1] != '/') {
            if (length + 1 >= capacity)
                return -1;
            buffer[length++] = '/';
        }
        if (r->name_length >= capacity - length)
            return -1;
        memcpy(buffer + length, s->names + r->name_offset, r->name_length);
        length += r->name_length;
    }
    buffer[length] = 0;
    return (int)length;
}

typedef struct {
    uint64_t offset;
    uint32_t length, index;
} NameKey;
static int name_compare(void *opaque, const void *left, const void *right) {
    DLSnapshot *s = opaque;
    const NameKey *a = left, *b = right;
    size_t common = a->length < b->length ? a->length : b->length;
    int result = memcmp(s->names + a->offset, s->names + b->offset, common);
    if (result)
        return result;
    if (a->length != b->length)
        return a->length < b->length ? -1 : 1;
    return a->index < b->index ? -1 : a->index != b->index;
}
static int name_index_compare(void *opaque, const void *left, const void *right) {
    DLSnapshot *s = opaque;
    uint32_t a = *(const uint32_t *)left, b = *(const uint32_t *)right;
    size_t al, bl;
    const char *an = dl_name(s, a, &al), *bn = dl_name(s, b, &bl);
    if (!an || !bn)
        return a < b ? -1 : a != b;
    int result = memcmp(an, bn, al < bl ? al : bl);
    if (result)
        return result;
    if (al != bl)
        return al < bl ? -1 : 1;
    return a < b ? -1 : a != b;
}
static int ordered_keys(const uint64_t *keys, const uint32_t *index, size_t count) {
    for (size_t i = 1; i < count; i++) {
        uint32_t a = index[i - 1], b = index[i];
        if (keys[a] > keys[b] || (keys[a] == keys[b] && a > b))
            return 0;
    }
    return 1;
}

// Sort compact keys, not random 152-byte records. Observation mappings can stay
// cold while radix passes operate on the much smaller key/index arrays.
static int sort_numeric(const uint64_t *keys, uint32_t *index, size_t n) {
    uint32_t *scratch = malloc(n * sizeof(uint32_t));
    if (!scratch)
        return ENOMEM;
    uint64_t first = keys[index[0]], varying = 0;
    for (size_t i = 1; i < n; i++)
        varying |= first ^ keys[index[i]];
    uint32_t *source = index, *destination = scratch;
    for (int shift = 0; shift < 64; shift += 8) {
        if (!(varying & (UINT64_C(255) << shift)))
            continue;
        size_t buckets[256] = {0};
        for (size_t i = 0; i < n; i++)
            buckets[(keys[source[i]] >> shift) & 255]++;
        size_t position = 0;
        for (int i = 0; i < 256; i++) {
            size_t length = buckets[i];
            buckets[i] = position;
            position += length;
        }
        for (size_t i = 0; i < n; i++) {
            unsigned byte = (keys[source[i]] >> shift) & 255;
            destination[buckets[byte]++] = source[i];
        }
        uint32_t *temporary = source;
        source = destination;
        destination = temporary;
    }
    if (source != index)
        memcpy(index, source, n * sizeof(uint32_t));
    free(scratch);
    return 0;
}
int dl_build_indexes(DLSnapshot *s) {
    size_t n = (size_t)s->header.count;
    if (n > SIZE_MAX / sizeof(uint64_t) - 2)
        return EOVERFLOW;
    if (!n)
        return 0;
    uint64_t *keys = malloc(n * sizeof(uint64_t));
    if (!keys)
        return ENOMEM;
    int error = 0;
    for (int order = 4; !error && order < DL_ORDERS; order++) {
        for (size_t i = 0; i < n; i++) {
            if ((error = dl_recycle_records(s, i)))
                break;
            keys[i] = ~(uint64_t)dl_total(&s->records[i], order - 4);
        }
        if (error)
            break;
        if (order > 4 && ordered_keys(keys, s->indexes[4], n)) {
            s->indexes[order] = s->indexes[4];
            continue;
        }
        s->indexes[order] = malloc(n * sizeof(uint32_t));
        if (!s->indexes[order]) {
            error = ENOMEM;
            break;
        }
        for (uint32_t i = 0; i < n; i++)
            s->indexes[order][i] = i;
        if (!ordered_keys(keys, s->indexes[order], n))
            error = sort_numeric(keys, s->indexes[order], n);
    }
    free(keys);
    if (error)
        return error;
    uint32_t *parents = malloc(n * sizeof(uint32_t));
    uint32_t *starts = calloc(n + 2, sizeof(uint32_t)), *positions = malloc((n + 1) * sizeof(uint32_t));
    if (!parents || !starts || !positions) {
        error = ENOMEM;
        goto done;
    }
    for (size_t i = 0; i < n; i++) {
        if ((error = dl_recycle_records(s, i)))
            goto done;
        parents[i] = s->records[i].parent;
        starts[(parents[i] == DL_NO_PARENT ? n : parents[i]) + 1]++;
    }
    for (size_t i = 1; i <= n + 1; i++)
        starts[i] += starts[i - 1];
    for (int measure = 0; measure < 3; measure++) {
        if (measure && s->indexes[measure + 4] == s->indexes[4]) {
            s->indexes[measure] = s->indexes[0];
            continue;
        }
        s->indexes[measure] = malloc(n * sizeof(uint32_t));
        if (!s->indexes[measure]) {
            error = ENOMEM;
            goto done;
        }
        memcpy(positions, starts, (n + 1) * sizeof(uint32_t));
        for (size_t i = 0; i < n; i++) {
            uint32_t index = s->indexes[measure + 4][i], parent = parents[index];
            s->indexes[measure][positions[parent == DL_NO_PARENT ? n : parent]++] = index;
        }
    }
    s->indexes[3] = malloc(n * sizeof(uint32_t));
    if (!s->indexes[3]) {
        error = ENOMEM;
        goto done;
    }
    // Group ascending IDs for name sorting: gathering compact name keys then
    // streams record pages instead of revisiting them in size-sorted order.
    memcpy(positions, starts, (n + 1) * sizeof(uint32_t));
    for (uint32_t i = 0; i < n; i++)
        s->indexes[3][positions[parents[i] == DL_NO_PARENT ? n : parents[i]]++] = i;
    for (size_t parent = 0; parent <= n; parent++) {
        size_t length = starts[parent + 1] - starts[parent];
        if (length > 4096) {
            NameKey *names = malloc(length * sizeof(NameKey));
            if (!names) {
                error = ENOMEM;
                goto done;
            }
            uint32_t previous = 0;
            for (size_t i = 0; i < length; i++) {
                uint32_t index = s->indexes[3][starts[parent] + i];
                error = dl_snapshot_recycle(s, (uint64_t)(index - previous) * sizeof(DLRecord));
                if (error)
                    break;
                previous = index;
                names[i] = (NameKey){s->records[index].name_offset, s->records[index].name_length, index};
            }
            if (!error) {
                qsort_r(names, length, sizeof(NameKey), s, name_compare);
                for (size_t i = 0; i < length; i++)
                    s->indexes[3][starts[parent] + i] = names[i].index;
            }
            free(names);
            if (error)
                goto done;
        } else if (length > 1)
            qsort_r(s->indexes[3] + starts[parent], length, sizeof(uint32_t), s, name_index_compare);
        if ((error = dl_snapshot_recycle(s, length * sizeof(DLRecord))))
            goto done;
    }
done:
    free(parents);
    free(starts);
    free(positions);
    return error;
}

typedef struct {
    int64_t device;
    uint64_t inode;
    uint32_t index;
} LinkKey;
typedef struct {
    DLSnapshot *snapshot;
    int error;
} LinkContext;
static int link_compare(void *opaque, const void *left, const void *right) {
    LinkContext *context = opaque;
    DLSnapshot *s = context->snapshot;
    const LinkKey *a = left, *b = right;
    if (a->device != b->device)
        return a->device < b->device ? -1 : 1;
    if (a->inode != b->inode)
        return a->inode < b->inode ? -1 : 1;
    int error = dl_snapshot_recycle(s, DL_PATH_CAP);
    if (error)
        context->error = error;
    char ap[DL_PATH_CAP], bp[DL_PATH_CAP];
    if (dl_path(s, a->index, ap, sizeof(ap)) < 0 || dl_path(s, b->index, bp, sizeof(bp)) < 0)
        return a->index < b->index ? -1 : a->index != b->index;
    return strcmp(ap, bp);
}
int dl_finalize(DLSnapshot *s) {
    size_t count = 0;
    for (uint32_t i = 0; i < s->header.count; i++) {
        int error = dl_recycle_records(s, i);
        if (error)
            return error;
        if (s->records[i].kind == DL_KIND_FILE && s->records[i].links > 1 &&
            s->records[i].disposition != DL_SKIP_FILESYSTEM)
            count++;
    }
    if (!count)
        return 0;
    LinkKey *links = malloc(count * sizeof(LinkKey));
    if (!links)
        return ENOMEM;
    size_t at = 0;
    for (uint32_t i = 0; i < s->header.count; i++) {
        int error = dl_recycle_records(s, i);
        if (error) {
            free(links);
            return error;
        }
        DLRecord *r = &s->records[i];
        if (r->kind == DL_KIND_FILE && r->links > 1 && r->disposition != DL_SKIP_FILESYSTEM)
            links[at++] = (LinkKey){r->device, r->inode, i};
    }
    LinkContext context = {s, 0};
    qsort_r(links, count, sizeof(LinkKey), &context, link_compare);
    if (context.error) {
        free(links);
        return context.error;
    }
    for (size_t i = 1; i < count; i++) {
        if ((i & 2047) == 0) {
            int error = dl_snapshot_recycle(s, 32 * 1024 * 1024);
            if (error) {
                free(links);
                return error;
            }
        }
        if (links[i - 1].device == links[i].device && links[i - 1].inode == links[i].inode)
            s->records[links[i].index].owner = 0;
    }
    free(links);
    return 0;
}

static void digest_update(CC_SHA256_CTX *context, const void *data, uint64_t length) {
    const uint8_t *bytes = data;
    while (length) {
        CC_LONG part = (CC_LONG)(length > 16777216 ? 16777216 : length);
        CC_SHA256_Update(context, bytes, part);
        bytes += part;
        length -= part;
    }
}

static int write_all(int fd, const void *bytes, size_t length, CC_SHA256_CTX *digest) {
    if (digest)
        digest_update(digest, bytes, length);
    while (length) {
        ssize_t result = write(fd, bytes, length);
        if (result < 0 && errno == EINTR)
            continue;
        if (result <= 0)
            return errno ? errno : EIO;
        bytes = (const char *)bytes + result;
        length -= (size_t)result;
    }
    return 0;
}

static int write_observations(int fd, DLSnapshot *s, int names, CC_SHA256_CTX *digest) {
    uint64_t length = names ? s->header.names_size : s->header.count * sizeof(DLRecord);
    for (uint64_t offset = 0; offset < length;) {
        size_t part = (size_t)(length - offset > 8 * 1024 * 1024 ? 8 * 1024 * 1024 : length - offset);
        const char *bytes = names ? s->names : (const char *)s->records;
        int error = write_all(fd, bytes + offset, part, digest);
        if (!error)
            error = dl_snapshot_recycle(s, part);
        if (error)
            return error;
        offset += part;
    }
    return 0;
}

int dl_snapshot_write(const char *path, DLSnapshot *s) {
    DLHeader *h = &s->header;
    h->magic = DL_MAGIC;
    h->version = 2;
    h->record_size = sizeof(DLRecord);
    h->records_offset = (sizeof(DLHeader) + 63) & ~(uint64_t)63;
    h->names_offset = h->records_offset + h->count * sizeof(DLRecord);
    uint64_t index_start = (h->names_offset + h->names_size + 3) & ~(uint64_t)3;
    uint64_t cursor = index_start;
    for (int order = 0; order < DL_ORDERS; order++) {
        int alias = -1;
        for (int previous = 0; previous < order; previous++)
            if (s->indexes[order] == s->indexes[previous]) {
                alias = previous;
                break;
            }
        h->indexes_offset[order] = alias >= 0 ? h->indexes_offset[alias] : cursor;
        if (alias < 0)
            cursor += h->count * sizeof(uint32_t);
    }
    h->file_size = cursor;
    int parent;
    const char *name;
    int error = dl_open_parent(path, &parent, &name);
    if (error)
        return error;
    char temporary[128];
    snprintf(temporary, sizeof(temporary), ".scan-%d-%08x.pending", getpid(), arc4random());
    int fd = openat(parent, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        error = errno;
        close(parent);
        return error;
    }
    uint8_t header[sizeof(DLHeader) + 64];
    memset(header, 0, sizeof(header));
    memset(h->digest, 0, sizeof(h->digest));
    memcpy(header, h, sizeof(*h));
    CC_SHA256_CTX digest;
    CC_SHA256_Init(&digest);
    digest_update(&digest, h, offsetof(DLHeader, digest));
    error = write_all(fd, header, (size_t)h->records_offset, NULL);
    if (!error)
        error = write_observations(fd, s, 0, &digest);
    if (!error)
        error = write_observations(fd, s, 1, &digest);
    uint8_t padding[4] = {0};
    if (!error)
        error = write_all(fd, padding, (size_t)(index_start - h->names_offset - h->names_size), &digest);
    for (int i = 0; !error && i < DL_ORDERS; i++) {
        int alias = 0;
        for (int j = 0; j < i; j++)
            if (h->indexes_offset[j] == h->indexes_offset[i])
                alias = 1;
        if (!alias)
            error = write_all(fd, s->indexes[i], (size_t)(h->count * sizeof(uint32_t)), &digest);
    }
    CC_SHA256_Final(h->digest, &digest);
    if (!error && pwrite(fd, h->digest, sizeof(h->digest), offsetof(DLHeader, digest)) != sizeof(h->digest))
        error = errno ? errno : EIO;
    if (!error && fsync(fd))
        error = errno;
    close(fd);
    if (!error && renameatx_np(parent, temporary, parent, name, RENAME_EXCL))
        error = errno;
    if (!error && fsync(parent))
        error = errno;
    if (error)
        unlinkat(parent, temporary, 0);
    close(parent);
    return error;
}

// Version-1 recovery-only checkpoints (DL_CHECKPOINT_MAGIC, no browse indexes)
// are no longer written; recovery still reads those left by earlier releases.
static int header_valid(const DLHeader *h, uint64_t length, int allow_checkpoint) {
    int checkpoint = allow_checkpoint && h->magic == DL_CHECKPOINT_MAGIC && h->version == 1 && !h->finalized &&
                     !h->statistics.finalized;
    if ((!checkpoint && (h->magic != DL_MAGIC || h->version != 2)) || h->record_size != sizeof(DLRecord) ||
        h->count > UINT32_MAX || h->roots_count > DL_MAX_ROOTS || h->first_id < 1 || h->generation < 1 ||
        h->count > (uint64_t)(INT64_MAX - h->first_id) || h->file_size != length)
        return 0;
    uint64_t records_offset = (sizeof(DLHeader) + 63) & ~(uint64_t)63;
    if (h->records_offset != records_offset || h->names_offset != records_offset + h->count * sizeof(DLRecord) ||
        h->names_size > length || h->names_offset > length - h->names_size)
        return 0;
    uint64_t start = (h->names_offset + h->names_size + 3) & ~(uint64_t)3;
    uint64_t cursor = start;
    for (int i = 0; i < DL_ORDERS; i++) {
        if (checkpoint) {
            if (h->indexes_offset[i])
                return 0;
            continue;
        }
        int alias = 0;
        for (int j = 0; j < i; j++)
            if (h->indexes_offset[j] == h->indexes_offset[i])
                alias = 1;
        if (!alias) {
            if (h->indexes_offset[i] != cursor)
                return 0;
            cursor += h->count * sizeof(uint32_t);
        }
    }
    return cursor == length;
}

int dl_records_valid(DLSnapshot *s, int indexes) {
    DLHeader header = s->header;
    // Validate bounds even when a different process has recomputed the hash.
    for (uint64_t i = 0; i < header.count; i++) {
        if (dl_recycle_records(s, i))
            return 0;
        DLRecord *r = &s->records[i];
        if (r->root >= header.roots_count || r->kind < DL_KIND_FILE || r->kind > DL_KIND_OTHER ||
            r->owner > 1 || r->disposition > DL_ERROR_BUDGET ||
            (r->parent == DL_NO_PARENT && (header.roots[r->root].record != i || r->depth != 0)) ||
            r->name_offset >= header.names_size || !r->name_length ||
            r->name_length >= header.names_size - r->name_offset ||
            s->names[r->name_offset + r->name_length] ||
            memchr(s->names + r->name_offset, 0, r->name_length) ||
            (r->parent == DL_NO_PARENT
                 ? s->names[r->name_offset] != '/'
                 : (memchr(s->names + r->name_offset, '/', r->name_length) ||
                    (r->name_length == 1 && s->names[r->name_offset] == '.') ||
                    (r->name_length == 2 && !memcmp(s->names + r->name_offset, "..", 2)))) ||
            !isfinite(r->observed) || r->observed < 0 || r->observed > 253402300799.0 ||
            r->modified_nsec >= 1000000000 || r->changed_nsec >= 1000000000 || r->depth > 128 ||
            (r->parent != DL_NO_PARENT &&
             (r->parent >= i || s->records[r->parent].kind != DL_KIND_DIR ||
              r->root != s->records[r->parent].root || r->depth != s->records[r->parent].depth + 1))) {
            return 0;
        }
        for (int order = 0; indexes && order < DL_ORDERS; order++)
            if (s->indexes[order][i] >= header.count) {
                return 0;
            }
    }
    for (uint32_t root = 0; root < header.roots_count; root++) {
        uint32_t i = header.roots[root].record, filesystem = header.roots[root].filesystem;
        if (i >= header.count || s->records[i].parent != DL_NO_PARENT || s->records[i].root != root) {
            return 0;
        }
        if (filesystem != DL_FILESYSTEM_LEGACY_APFS) {
            uint64_t offset = filesystem - 1;
            if (offset >= header.names_size ||
                !memchr(s->names + offset, 0,
                        (size_t)(header.names_size - offset < DL_FILESYSTEM_NAME ? header.names_size - offset
                                                                                 : DL_FILESYSTEM_NAME)))
                return 0;
        }
    }
    return 1;
}

const char *dl_root_filesystem(const DLSnapshot *s, uint32_t root) {
    if (root >= s->header.roots_count)
        return NULL;
    uint32_t filesystem = s->header.roots[root].filesystem;
    if (filesystem == DL_FILESYSTEM_LEGACY_APFS)
        return "apfs";
    // Bounds and termination were established by dl_records_valid.
    const char *name = s->names + (filesystem - 1);
    return *name ? name : NULL;
}

// Completed snapshots are immutable once renamed into place. Remember which
// file versions passed full digest/record validation so that every additional
// SQLite connection (export readers, CLI, app) maps them without rehashing.
typedef struct {
    dev_t device;
    ino_t inode;
    off_t size;
    struct timespec modified, changed;
} FileVersion;
#define VALIDATED_CAPACITY 64
static pthread_mutex_t validated_lock = PTHREAD_MUTEX_INITIALIZER;
static FileVersion validated[VALIDATED_CAPACITY];
static size_t validated_count, validated_next;
static _Atomic uint64_t validations;
static FileVersion file_version(const struct stat *info) {
    FileVersion v;
    memset(&v, 0, sizeof(v));
    v.device = info->st_dev;
    v.inode = info->st_ino;
    v.size = info->st_size;
    v.modified = info->st_mtimespec;
    v.changed = info->st_ctimespec;
    return v;
}
static int version_validated(const FileVersion *v) {
    int found = 0;
    pthread_mutex_lock(&validated_lock);
    for (size_t i = 0; !found && i < validated_count; i++)
        found = !memcmp(&validated[i], v, sizeof(*v));
    pthread_mutex_unlock(&validated_lock);
    return found;
}
static void remember_validated(const FileVersion *v) {
    pthread_mutex_lock(&validated_lock);
    validated[validated_next] = *v;
    validated_next = (validated_next + 1) % VALIDATED_CAPACITY;
    if (validated_count < VALIDATED_CAPACITY)
        validated_count++;
    pthread_mutex_unlock(&validated_lock);
}
uint64_t dl_snapshot_validations(void) { return atomic_load(&validations); }

static int snapshot_open(const char *path, DLSnapshot *s, int allow_checkpoint, int cached) {
    memset(s, 0, sizeof(*s));
    int fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC);
    if (fd < 0)
        return errno;
    struct stat info;
    DLHeader header;
    if (fstat(fd, &info) || !S_ISREG(info.st_mode) || pread(fd, &header, sizeof(header), 0) != sizeof(header) ||
        !header_valid(&header, (uint64_t)info.st_size, allow_checkpoint)) {
        close(fd);
        return EINVAL;
    }
    void *mapping = mmap(NULL, (size_t)info.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (mapping == MAP_FAILED) {
        int error = errno;
        close(fd);
        return error;
    }
    s->mapping = mapping;
    s->mapping_length = (size_t)info.st_size;
    s->header = header;
    s->read_descriptor = fd + 1;
    s->mapped_indexes = header.magic == DL_MAGIC;
    s->records = (DLRecord *)((char *)mapping + header.records_offset);
    s->names = (char *)mapping + header.names_offset;
    if (s->mapped_indexes)
        for (int i = 0; i < DL_ORDERS; i++)
            s->indexes[i] = (uint32_t *)((char *)mapping + header.indexes_offset[i]);
    FileVersion version = file_version(&info);
    cached = cached && header.magic == DL_MAGIC;
    if (cached && version_validated(&version))
        return 0;
    atomic_fetch_add(&validations, 1);
    CC_SHA256_CTX digest;
    uint8_t hash[32];
    CC_SHA256_Init(&digest);
    digest_update(&digest, &header, offsetof(DLHeader, digest));
    for (uint64_t offset = header.records_offset; offset < header.file_size;) {
        size_t count = (size_t)(header.file_size - offset > 8 * 1024 * 1024 ? 8 * 1024 * 1024
                                                                            : header.file_size - offset);
        digest_update(&digest, (char *)s->mapping + offset, count);
        offset += count;
        if (dl_snapshot_recycle(s, count)) {
            dl_snapshot_close(s);
            return EIO;
        }
    }
    CC_SHA256_Final(hash, &digest);
    if (memcmp(hash, header.digest, sizeof(hash))) {
        dl_snapshot_close(s);
        return EINVAL;
    }
    int checkpoint = header.magic == DL_CHECKPOINT_MAGIC;
    if (!dl_records_valid(s, !checkpoint)) {
        dl_snapshot_close(s);
        return EINVAL;
    }
    madvise(s->mapping, (size_t)info.st_size, MADV_DONTNEED);
    if (cached)
        remember_validated(&version);
    return 0;
}
int dl_snapshot_open(const char *path, DLSnapshot *s) { return snapshot_open(path, s, 0, 0); }
int dl_snapshot_open_cached(const char *path, DLSnapshot *s) { return snapshot_open(path, s, 0, 1); }
static int journal_path(const char *path) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC);
    if (fd < 0)
        return 0;
    uint64_t magic = 0;
    (void)pread(fd, &magic, sizeof(magic), 0);
    close(fd);
    return magic == DL_JOURNAL_MAGIC;
}
int dl_snapshot_statistics(const char *path, int64_t generation, DLStats *statistics) {
    DLSnapshot snapshot;
    int error = snapshot_open(path, &snapshot, 0, 0);
    if (error)
        return error;
    if (snapshot.header.generation != generation)
        error = EINVAL;
    else
        *statistics = snapshot.header.statistics;
    dl_snapshot_close(&snapshot);
    return error;
}

// A provisional observation set: an incremental journal, a legacy version-1
// checkpoint, or a legacy unfinalized version-2 snapshot. Each is read and
// validated once, then promoted from memory.
typedef struct {
    DLSnapshot snapshot;
    int journal;
} Provisional;
static void release_provisional(Provisional *p) {
    if (p->journal)
        dl_journal_dispose(&p->snapshot);
    else
        dl_snapshot_close(&p->snapshot);
}
static int load_provisional(const char *path, int64_t generation, Provisional *p) {
    p->journal = journal_path(path);
    int error = p->journal ? dl_journal_read(path, generation, &p->snapshot)
                           : snapshot_open(path, &p->snapshot, 1, 0);
    if (error)
        return error;
    const DLHeader *h = &p->snapshot.header;
    if (h->generation != generation || h->finalized || h->statistics.finalized) {
        release_provisional(p);
        return EINVAL;
    }
    return 0;
}
static int promote_provisional(Provisional *p, const char *source, const char *destination) {
    if (!p->journal && p->snapshot.header.magic == DL_MAGIC)
        return renamex_np(source, destination, RENAME_EXCL) ? errno : 0;
    int error = dl_build_indexes(&p->snapshot);
    if (!error)
        error = dl_snapshot_write(destination, &p->snapshot);
    dl_free_indexes(&p->snapshot);
    return error;
}
int dl_recover_checkpoint(const char *destination, int64_t generation, DLStats *statistics) {
    int error = dl_snapshot_statistics(destination, generation, statistics);
    char *checkpoint = NULL, *next = NULL;
    if (asprintf(&checkpoint, "%s.checkpoint", destination) < 0 ||
        asprintf(&next, "%s.checkpoint-next", destination) < 0) {
        free(checkpoint);
        free(next);
        return ENOMEM;
    }
    if (error == ENOENT) {
        // A complete legacy next checkpoint can survive interruption just before
        // its swap. Journals publish their first frame by renaming, so both names
        // coexist (and two sets are held) only for those legacy files.
        Provisional first = {0}, second = {0};
        int e1 = load_provisional(checkpoint, generation, &first);
        int e2 = load_provisional(next, generation, &second);
        int use_next =
            !e2 && (e1 || second.snapshot.header.statistics.entries > first.snapshot.header.statistics.entries);
        if (!e1 && use_next)
            release_provisional(&first);
        if (!e2 && !use_next)
            release_provisional(&second);
        Provisional *chosen = use_next ? &second : &first;
        error = use_next ? e2 : e1;
        if (!error) {
            *statistics = chosen->snapshot.header.statistics;
            error = promote_provisional(chosen, use_next ? next : checkpoint, destination);
            release_provisional(chosen);
        }
        if (!error)
            error = dl_fsync_parent(destination);
        if (e1 && e2)
            error = e1 != ENOENT ? e1 : e2;
    }
    if (!error) {
        unlink(checkpoint);
        unlink(next);
    }
    free(checkpoint);
    free(next);
    return error;
}

void dl_snapshot_close(DLSnapshot *s) {
    if (s->read_descriptor)
        close(s->read_descriptor - 1);
    if (s->mapping)
        munmap(s->mapping, s->mapping_length);
    memset(s, 0, sizeof(*s));
}

int64_t dl_last_id(const char *directory) {
    DIR *dir = opendir(directory);
    if (!dir)
        return 0;
    struct dirent *entry;
    int64_t maximum = 0;
    while ((entry = readdir(dir))) {
        long long generation;
        char extra;
        if (sscanf(entry->d_name, "%lld.dls%c", &generation, &extra) != 1)
            continue;
        int fd = openat(dirfd(dir), entry->d_name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0)
            continue;
        DLHeader h;
        struct stat info;
        if (fstat(fd, &info) || pread(fd, &h, sizeof(h), 0) != sizeof(h) ||
            !header_valid(&h, (uint64_t)info.st_size, 0) || h.generation != generation) {
            close(fd);
            closedir(dir);
            errno = EILSEQ;
            return -1;
        }
        if (h.count) {
            int64_t last = h.first_id + (int64_t)h.count - 1;
            if (last > maximum)
                maximum = last;
        }
        close(fd);
    }
    closedir(dir);
    return maximum;
}

int dl_decode_row(const void *bytes, size_t length, DLRow *row) {
    if (length < sizeof(DLRow))
        return 0;
    memcpy(row, bytes, sizeof(*row));
    return row->magic == DL_ROW_MAGIC && row->path_length == length - sizeof(DLRow) && row->path_length < DL_PATH_CAP &&
           row->path_length > 0;
}
