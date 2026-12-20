// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

/* Experimental scanner. Uses only caller-created disposable fixtures. */
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>

static uint64_t entries, files, directories, links, calls, errors;
static uint64_t logical, allocated, data_logical, data_allocated;
static int show_rows, first_row = 1;

static void json_string(const char *s) {
    putchar('"');
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        if (*p == '"' || *p == '\\') { putchar('\\'); putchar(*p); }
        else if (*p < 32) printf("\\u%04x", *p);
        else putchar(*p);
    }
    putchar('"');
}

static void error_row(const char *relative, int code) {
    errors++;
    if (!show_rows) return;
    if (!first_row) putchar(',');
    first_row = 0;
    printf("{\"path\":"); json_string(relative);
    printf(",\"errno\":%d}", code);
}

static void scan(const char *path, const char *relative) {
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (fd < 0) { error_row(relative, errno); return; }
    struct attrlist request = {0};
    request.bitmapcount = ATTR_BIT_MAP_COUNT;
    request.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_ERROR |
        ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_FILEID;
    request.fileattr = ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE |
        ATTR_FILE_DATALENGTH | ATTR_FILE_DATAALLOCSIZE;
    unsigned char buffer[64 * 1024] __attribute__((aligned(8)));
    for (;;) {
        calls++;
        int count = getattrlistbulk(fd, &request, buffer, sizeof(buffer), FSOPT_PACK_INVAL_ATTRS);
        if (count < 0) { error_row(relative, errno); break; }
        if (!count) break;
        unsigned char *record = buffer;
        for (int i = 0; i < count; i++) {
            uint32_t length, item_error, kind;
            attribute_set_t returned;
            attrreference_t name_reference;
            uint64_t file_id;
            off_t total_size = 0, total_alloc = 0, data_size = 0, data_alloc = 0;
            if (record + sizeof(length) > buffer + sizeof(buffer)) {
                error_row(relative, EIO); close(fd); return;
            }
            memcpy(&length, record, sizeof(length));
            if (length < 48 || length > (size_t)(buffer + sizeof(buffer) - record)) {
                error_row(relative, EIO); close(fd); return;
            }
            unsigned char *field = record;
            #define READ(value) do { memcpy(&(value), field, sizeof(value)); field += sizeof(value); } while (0)
            READ(length); READ(returned); READ(item_error);
            unsigned char *name_field = field;
            READ(name_reference); READ(kind); READ(file_id);
            // File attributes are absent for directories even with PACK_INVAL_ATTRS.
            if (returned.fileattr) {
                if (returned.fileattr != request.fileattr || length < 80) {
                    error_row(relative, EIO); close(fd); return;
                }
                READ(total_size); READ(total_alloc); READ(data_size); READ(data_alloc);
            }
            #undef READ
            if (length < (size_t)(field - record) || record + length > buffer + sizeof(buffer)) {
                error_row(relative, EIO); close(fd); return;
            }
            size_t name_offset = (size_t)(name_field - record) + name_reference.attr_dataoffset;
            if (name_reference.attr_dataoffset < 0 || name_offset >= length || !name_reference.attr_length ||
                name_reference.attr_length > length - name_offset ||
                record[name_offset + name_reference.attr_length - 1] != 0) {
                error_row(relative, EIO); close(fd); return;
            }
            const char *name = (const char *)(record + name_offset);
            char *child_path = NULL, *child_relative = NULL;
            if (asprintf(&child_path, "%s/%s", path, name) < 0 ||
                asprintf(&child_relative, "%s%s%s", relative, *relative ? "/" : "", name) < 0) abort();
            entries++;
            if (item_error) { error_row(child_relative, item_error); }
            else {
                if (kind == VREG) {
                    files++;
                    if (returned.fileattr & ATTR_FILE_TOTALSIZE) logical += total_size;
                    if (returned.fileattr & ATTR_FILE_ALLOCSIZE) allocated += total_alloc;
                    if (returned.fileattr & ATTR_FILE_DATALENGTH) data_logical += data_size;
                    if (returned.fileattr & ATTR_FILE_DATAALLOCSIZE) data_allocated += data_alloc;
                } else if (kind == VDIR) directories++;
                else if (kind == VLNK) links++;
                if (show_rows) {
                    if (!first_row) putchar(',');
                    first_row = 0;
                    printf("{\"path\":"); json_string(child_relative);
                    printf(",\"kind\":%u,\"file_id\":%llu,\"file_attributes\":%u", kind,
                        (unsigned long long)file_id, returned.fileattr);
                    printf(",\"total_size\":%lld,\"total_allocated\":%lld,\"data_size\":%lld,\"data_allocated\":%lld}",
                        (long long)total_size, (long long)total_alloc, (long long)data_size, (long long)data_alloc);
                }
                if (kind == VDIR) scan(child_path, child_relative);
            }
            free(child_path); free(child_relative);
            record += length;
        }
    }
    close(fd);
}

int main(int argc, char **argv) {
    if (argc < 2) return 64;
    show_rows = argc > 2 && strcmp(argv[2], "--rows") == 0;
    struct timespec start, end;
    clock_gettime(CLOCK_MONOTONIC, &start);
    if (show_rows) printf("{\"rows\":[");
    else printf("{");
    scan(argv[1], "");
    clock_gettime(CLOCK_MONOTONIC, &end);
    if (show_rows) printf("],");
    printf("\"entries\":%llu,\"files\":%llu,\"directories\":%llu,\"symlinks\":%llu,\"calls\":%llu,\"errors\":%llu,",
        entries, files, directories, links, calls, errors);
    printf("\"logical_all_forks\":%llu,\"allocated_all_forks\":%llu,\"logical_data_fork\":%llu,\"allocated_data_fork\":%llu,",
        logical, allocated, data_logical, data_allocated);
    printf("\"seconds\":%.9f}\n", (end.tv_sec-start.tv_sec)+(end.tv_nsec-start.tv_nsec)/1e9);
    return errors ? 2 : 0;
}
