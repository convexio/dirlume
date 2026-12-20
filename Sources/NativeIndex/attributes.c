// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <time.h>
#include <unistd.h>

static double observed_now(void) {
    struct timespec value;
    clock_gettime(CLOCK_REALTIME, &value);
    return (double)value.tv_sec + (double)value.tv_nsec / 1e9;
}

static uint16_t type_mode(uint32_t type) {
    switch (type) {
    case VREG:
        return S_IFREG;
    case VDIR:
        return S_IFDIR;
    case VLNK:
        return S_IFLNK;
    case VBLK:
        return S_IFBLK;
    case VCHR:
        return S_IFCHR;
    case VFIFO:
        return S_IFIFO;
    case VSOCK:
        return S_IFSOCK;
    default:
        return 0;
    }
}

int dl_record_at(int directory, const char *path, DLRecord *record) {
    memset(record, 0, sizeof(*record));
    record->logical = record->allocated = record->data = record->data_allocated = -1;
    record->owner = 1;
    record->kind = DL_KIND_OTHER;
    record->parent = DL_NO_PARENT;
    record->observed = observed_now();
    struct stat info;
    if (fstatat(directory, path, &info, AT_SYMLINK_NOFOLLOW)) {
        record->disposition = DL_ERROR_POSIX;
        record->error = errno;
        return -1;
    }
    record->valid = DL_VALID_TOKEN;
    record->device = info.st_dev;
    record->inode = info.st_ino;
    record->size = info.st_size;
    record->mode = info.st_mode;
    record->links = info.st_nlink;
    record->modified_sec = info.st_mtimespec.tv_sec;
    record->modified_nsec = (uint32_t)info.st_mtimespec.tv_nsec;
    record->changed_sec = info.st_ctimespec.tv_sec;
    record->changed_nsec = (uint32_t)info.st_ctimespec.tv_nsec;
    record->flags = info.st_flags;
    record->kind = S_ISREG(info.st_mode)   ? DL_KIND_FILE
                   : S_ISDIR(info.st_mode) ? DL_KIND_DIR
                   : S_ISLNK(info.st_mode) ? DL_KIND_SYMLINK
                                           : DL_KIND_OTHER;
    if (record->kind == DL_KIND_FILE) {
        record->data = info.st_size;
        record->valid |= DL_VALID_DATA;
        struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT,
                                   .commonattr = ATTR_CMN_RETURNED_ATTRS,
                                   .fileattr = ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH |
                                               ATTR_FILE_DATAALLOCSIZE};
        uint8_t bytes[128];
        if (!getattrlistat(directory, path, &request, bytes, sizeof(bytes), FSOPT_NOFOLLOW)) {
            uint32_t length;
            attribute_set_t returned;
            memcpy(&length, bytes, 4);
            memcpy(&returned, bytes + 4, sizeof(returned));
            size_t offset = 24;
            uint32_t bits[] = {ATTR_FILE_TOTALSIZE, ATTR_FILE_ALLOCSIZE, ATTR_FILE_DATALENGTH, ATTR_FILE_DATAALLOCSIZE};
            int64_t *values[] = {&record->logical, &record->allocated, &record->data, &record->data_allocated};
            for (int i = 0; i < 4; i++)
                if (returned.fileattr & bits[i]) {
                    if (length > sizeof(bytes) || offset + 8 > length)
                        break;
                    memcpy(values[i], bytes + offset, 8);
                    offset += 8;
                    if (*values[i] >= 0)
                        record->valid |= DL_VALID_LOGICAL << i;
                }
        }
        if ((record->valid & (DL_VALID_LOGICAL | DL_VALID_ALLOCATED)) != (DL_VALID_LOGICAL | DL_VALID_ALLOCATED))
            record->disposition = DL_ERROR_ATTRIBUTES;
    }
    return 0;
}

int dl_mount_status_at(int directory, const char *path, uint32_t *status) {
    struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT,
                               .commonattr = ATTR_CMN_RETURNED_ATTRS,
                               .dirattr = ATTR_DIR_MOUNTSTATUS};
    uint8_t bytes[64];
    if (getattrlistat(directory, path, &request, bytes, sizeof(bytes), FSOPT_NOFOLLOW))
        return errno;
    uint32_t length;
    attribute_set_t returned;
    memcpy(&length, bytes, 4);
    memcpy(&returned, bytes + 4, sizeof(returned));
    if (length < 28 || length > sizeof(bytes) || !(returned.dirattr & ATTR_DIR_MOUNTSTATUS))
        return ENOTSUP;
    memcpy(status, bytes + 24, 4);
    return 0;
}

// PACK_INVAL_ATTRS fixes the common and applicable type-group layout, but never
// makes an invalid value known. The inapplicable directory/file group is omitted.
// Every supplied value is separately checked against its returned-attribute mask.
int dl_parse_bulk(const void *buffer, size_t capacity, int count, DLRecord *records, const char **names,
                  size_t *lengths, int limit) {
    if (count < 0 || limit < 0 || count > limit || (!buffer && capacity) || (!records && count) || (!names && count) ||
        (!lengths && count))
        return -1;
    if (!count)
        return 0;
    const uint8_t *start = buffer, *end = start + capacity;
    int output = 0;
    double observed = observed_now();
    for (int i = 0; i < count; i++) {
        uint32_t length;
        if ((size_t)(end - start) < 92)
            return -1;
        memcpy(&length, start, 4);
        if (length < 92 || length > (size_t)(end - start) || (length & 7))
            return -1;
        attribute_set_t returned;
        memcpy(&returned, start + 4, sizeof(returned));
        uint32_t error;
        memcpy(&error, start + 24, 4);
        uint32_t object_type;
        memcpy(&object_type, start + 40, 4);
        size_t fixed = object_type == VDIR ? 108 : object_type == VREG ? 128 : 92;
        if (length < fixed)
            return -1;
        attrreference_t reference;
        memcpy(&reference, start + 28, sizeof(reference));
        int64_t name_offset = 28 + (int64_t)reference.attr_dataoffset;
        if (!(returned.commonattr & ATTR_CMN_NAME) || name_offset < (int64_t)fixed || reference.attr_length < 2 ||
            reference.attr_length > DL_PATH_CAP || (uint64_t)name_offset + reference.attr_length > length)
            return -1;
        const char *name = (const char *)start + name_offset;
        size_t name_length = reference.attr_length - 1;
        if (name[name_length] || memchr(name, 0, name_length) || memchr(name, '/', name_length))
            return -1;
        if ((name_length == 1 && name[0] == '.') || (name_length == 2 && !memcmp(name, "..", 2))) {
            start += length;
            continue;
        }
        if (output == limit)
            return -1;
        DLRecord *r = &records[output];
        memset(r, 0, sizeof(*r));
        r->logical = r->allocated = r->data = r->data_allocated = -1;
        r->owner = 1;
        r->observed = observed;
        uint32_t device, type, mode, directory_links = 0, mount_status = 0, file_links = 0;
        struct timespec modified, changed;
        memcpy(&device, start + 36, 4);
        memcpy(&type, start + 40, 4);
        memcpy(&modified, start + 44, 16);
        memcpy(&changed, start + 60, 16);
        memcpy(&mode, start + 76, 4);
        memcpy(&r->flags, start + 80, 4);
        memcpy(&r->inode, start + 84, 8);
        if (type == VDIR) {
            memcpy(&directory_links, start + 92, 4);
            memcpy(&mount_status, start + 96, 4);
        }
        if (type == VREG)
            memcpy(&file_links, start + 92, 4);
        r->device = (int32_t)device;
        r->mode = (uint16_t)mode | type_mode(type);
        r->modified_sec = modified.tv_sec;
        r->modified_nsec = (uint32_t)modified.tv_nsec;
        r->changed_sec = changed.tv_sec;
        r->changed_nsec = (uint32_t)changed.tv_nsec;
        r->kind = type == VREG   ? DL_KIND_FILE
                  : type == VDIR ? DL_KIND_DIR
                  : type == VLNK ? DL_KIND_SYMLINK
                                 : DL_KIND_OTHER;
        r->links = type == VDIR ? directory_links : file_links;
        if (type == VDIR && (returned.dirattr & ATTR_DIR_DATALENGTH))
            memcpy(&r->size, start + 100, 8);
        const uint32_t token_mask = ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME |
                                    ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_FILEID;
        if ((returned.commonattr & token_mask) == token_mask && modified.tv_nsec >= 0 &&
            modified.tv_nsec < 1000000000 && changed.tv_nsec >= 0 && changed.tv_nsec < 1000000000 &&
            ((type == VDIR && (returned.dirattr & ATTR_DIR_LINKCOUNT) && (returned.dirattr & ATTR_DIR_DATALENGTH)) ||
             (type != VDIR && (returned.fileattr & ATTR_FILE_LINKCOUNT))))
            r->valid |= DL_VALID_TOKEN;
        if (type == VREG) {
            int64_t *values[] = {&r->logical, &r->allocated, &r->data, &r->data_allocated};
            const uint32_t masks[] = {ATTR_FILE_TOTALSIZE, ATTR_FILE_ALLOCSIZE, ATTR_FILE_DATALENGTH,
                                      ATTR_FILE_DATAALLOCSIZE};
            for (int v = 0; v < 4; v++)
                if (returned.fileattr & masks[v]) {
                    memcpy(values[v], start + 96 + 8 * v, 8);
                    if (*values[v] >= 0)
                        r->valid |= DL_VALID_LOGICAL << v;
                }
            r->size = r->data >= 0 ? r->data : 0;
            if (!(r->valid & DL_VALID_DATA))
                r->valid &= ~(uint32_t)DL_VALID_TOKEN;
        }
        if (error) {
            r->disposition = DL_ERROR_POSIX;
            r->error = error;
        } else if (!(r->valid & DL_VALID_TOKEN) ||
                   (type == VREG &&
                    (r->valid & (DL_VALID_LOGICAL | DL_VALID_ALLOCATED)) != (DL_VALID_LOGICAL | DL_VALID_ALLOCATED)))
            r->disposition = DL_ERROR_ATTRIBUTES;
        if (type == VDIR && (returned.dirattr & ATTR_DIR_MOUNTSTATUS)) {
            if (mount_status & DIR_MNTSTATUS_TRIGGER)
                r->disposition = DL_SKIP_TRIGGER;
            else if (mount_status & DIR_MNTSTATUS_MNTPOINT)
                r->disposition = DL_SKIP_FILESYSTEM;
        }
        // Firmlink attributes describe the link, not its target. Resolve with
        // the conservative observer rather than pretending it is an ordinary dir.
        if (r->flags & SF_FIRMLINK)
            r->disposition = DL_SKIP_FILESYSTEM;
        if (type == VDIR && (r->flags & SF_DATALESS))
            r->disposition = DL_SKIP_CLOUD;
        names[output] = name;
        lengths[output] = name_length;
        output++;
        start += length;
    }
    return output;
}

const char *dl_error_message(uint32_t disposition) {
    switch (disposition) {
    case DL_ERROR_POSIX:
        return "Filesystem observation failed";
    case DL_ERROR_CHANGED:
        return "Directory changed during scan; rescan required";
    case DL_ERROR_DEPTH:
        return "Directory depth exceeds 128; scope is partial";
    case DL_SKIP_FILESYSTEM:
        return "Filesystem boundary skipped; select this volume explicitly";
    case DL_SKIP_CLOUD:
        return "Online-only directory not enumerated; no content was downloaded";
    case DL_SKIP_TRIGGER:
        return "Mount trigger skipped; implicit mounting is disabled";
    case DL_ERROR_ATTRIBUTES:
        return "Filesystem attributes incomplete; observation is unknown";
    case DL_ERROR_BUDGET:
        return "Open-directory budget exhausted; scope is partial";
    default:
        return NULL;
    }
}
