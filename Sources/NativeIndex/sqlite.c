// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct Map {
    DLSnapshot snapshot;
    struct Map *next;
} Map;
typedef struct Context Context;
typedef struct Table {
    sqlite3_vtab base;
    const char *directory;
    Map *maps;
    Context *context;
    struct Table *next;
    int cursors;
} Table;
// Header ranges of the snapshot directory, keyed by the directory's own change
// token. An identifier outside every range is answered without rereading headers.
typedef struct {
    int64_t generation, first_id;
    uint64_t count;
} Range;
struct Context {
    char *directory;
    Table *tables;
    int references;
    int ranges_valid;
    struct stat ranges_token;
    Range *ranges;
    size_t range_count;
};
static void release_context(void *opaque) {
    Context *context = opaque;
    if (!--context->references) {
        free(context->ranges);
        free(context->directory);
        free(context);
    }
}
typedef struct {
    sqlite3_vtab_cursor base;
    DLSnapshot *s;
    uint64_t position, end;
    int recycle_error;
    int order, eof, has_parent, parent_is_null, has_id, has_kind, has_owner, has_data;
    uint32_t parent;
    int64_t id, minimum_id, data, parent_id;
    int kind, owner, has_issue, issue;
    int has_seek;
    int64_t seek_value, seek_id;
    const void *seek_name;
    int seek_name_length;
} Cursor;

static int connect_table(sqlite3 *db, void *aux, int argc, const char *const *argv, sqlite3_vtab **output,
                         char **error) {
    (void)argc;
    (void)argv;
    (void)error;
    int result = sqlite3_declare_vtab(
        db,
        "CREATE TABLE x(id INTEGER,generation INTEGER,parent INTEGER,depth INTEGER,path BLOB,name BLOB,display "
        "TEXT,kind TEXT,object TEXT,logical INTEGER,allocated INTEGER,data INTEGER,count INTEGER,unknown "
        "INTEGER,owner INTEGER,payload BLOB,filesystem TEXT,after_value INTEGER HIDDEN,after_id INTEGER "
        "HIDDEN,after_name BLOB HIDDEN,issue INTEGER HIDDEN)");
    if (result != SQLITE_OK)
        return result;
    Table *table = calloc(1, sizeof(*table));
    if (!table)
        return SQLITE_NOMEM;
    Context *context = aux;
    table->directory = context->directory;
    table->context = context;
    table->next = context->tables;
    context->tables = table;
    context->references++;
    *output = &table->base;
    return SQLITE_OK;
}
static int disconnect_table(sqlite3_vtab *vtab) {
    Table *table = (Table *)vtab;
    Map *map = table->maps;
    while (map) {
        Map *next = map->next;
        dl_snapshot_close(&map->snapshot);
        free(map);
        map = next;
    }
    Table **link = &table->context->tables;
    while (*link && *link != table)
        link = &(*link)->next;
    if (*link)
        *link = table->next;
    release_context(table->context);
    free(table);
    return SQLITE_OK;
}
static int load(Table *table, int64_t generation, DLSnapshot **output) {
    for (Map *m = table->maps; m; m = m->next)
        if (m->snapshot.header.generation == generation) {
            *output = &m->snapshot;
            return SQLITE_OK;
        }
    char *path = sqlite3_mprintf("%s/%lld.dls", table->directory, generation);
    if (!path)
        return SQLITE_NOMEM;
    Map *map = calloc(1, sizeof(*map));
    if (!map) {
        sqlite3_free(path);
        return SQLITE_NOMEM;
    }
    int error = dl_snapshot_open_cached(path, &map->snapshot);
    sqlite3_free(path);
    if (!error && map->snapshot.header.generation != generation) {
        dl_snapshot_close(&map->snapshot);
        error = EINVAL;
    }
    if (error) {
        free(map);
        if (error == ENOENT) {
            *output = NULL;
            return SQLITE_OK;
        }
        sqlite3_free(table->base.zErrMsg);
        table->base.zErrMsg = sqlite3_mprintf("Native scan snapshot failed validation (%d)", error);
        return SQLITE_CORRUPT;
    }
    map->next = table->maps;
    table->maps = map;
    *output = &map->snapshot;
    return SQLITE_OK;
}
static int same_directory(const struct stat *a, const struct stat *b) {
    return a->st_dev == b->st_dev && a->st_ino == b->st_ino && a->st_mtimespec.tv_sec == b->st_mtimespec.tv_sec &&
           a->st_mtimespec.tv_nsec == b->st_mtimespec.tv_nsec && a->st_ctimespec.tv_sec == b->st_ctimespec.tv_sec &&
           a->st_ctimespec.tv_nsec == b->st_ctimespec.tv_nsec;
}
// Reads every snapshot header once per directory change (publication, deletion).
static int load_ranges(Context *context) {
    struct stat token;
    if (stat(context->directory, &token)) {
        context->ranges_valid = 0;
        context->range_count = 0;
        return SQLITE_OK; // No catalog directory: no native identifiers.
    }
    if (context->ranges_valid && same_directory(&token, &context->ranges_token))
        return SQLITE_OK;
    context->ranges_valid = 0;
    context->range_count = 0;
    DIR *dir = opendir(context->directory);
    if (!dir)
        return SQLITE_OK;
    struct dirent *entry;
    int result = SQLITE_OK;
    size_t capacity = 0;
    while ((entry = readdir(dir))) {
        long long generation;
        char extra;
        if (sscanf(entry->d_name, "%lld.dls%c", &generation, &extra) != 1)
            continue;
        int fd = openat(dirfd(dir), entry->d_name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        DLHeader header;
        if (fd < 0) {
            result = SQLITE_CANTOPEN;
            break;
        }
        ssize_t length = pread(fd, &header, sizeof(header), 0);
        close(fd);
        if (length != sizeof(header) || header.magic != DL_MAGIC || header.generation != generation) {
            result = SQLITE_CORRUPT;
            break;
        }
        if (context->range_count == capacity) {
            size_t grown = capacity ? capacity * 2 : 16;
            Range *ranges = realloc(context->ranges, grown * sizeof(Range));
            if (!ranges) {
                result = SQLITE_NOMEM;
                break;
            }
            context->ranges = ranges;
            capacity = grown;
        }
        context->ranges[context->range_count++] = (Range){generation, header.first_id, header.count};
    }
    closedir(dir);
    if (result != SQLITE_OK) {
        context->range_count = 0;
        return result;
    }
    // A publication racing this listing changes the directory token again.
    context->ranges_token = token;
    context->ranges_valid = 1;
    return SQLITE_OK;
}
static int load_id(Table *table, int64_t id, DLSnapshot **output) {
    *output = NULL;
    for (Map *m = table->maps; m; m = m->next) {
        DLHeader *h = &m->snapshot.header;
        if (id >= h->first_id && (uint64_t)(id - h->first_id) < h->count) {
            *output = &m->snapshot;
            return SQLITE_OK;
        }
    }
    int result = load_ranges(table->context);
    for (size_t i = 0; result == SQLITE_OK && i < table->context->range_count; i++) {
        Range range = table->context->ranges[i];
        if (id < range.first_id || (uint64_t)(id - range.first_id) >= range.count)
            continue;
        DLSnapshot *s = NULL;
        result = load(table, range.generation, &s);
        if (result == SQLITE_OK && s && id >= s->header.first_id &&
            (uint64_t)(id - s->header.first_id) < s->header.count) {
            *output = s;
            return SQLITE_OK;
        }
    }
    return result;
}

static int best_index(sqlite3_vtab *vtab, sqlite3_index_info *info) {
    (void)vtab;
    char constraints[40];
    int length = 0, argument = 1, parent = 0, generation = 0, identifier = 0;
    for (int i = 0; i < info->nConstraint && length < 35; i++) {
        struct sqlite3_index_constraint *c = &info->aConstraint[i];
        if (!c->usable)
            continue;
        char key = 0;
        if (c->op == SQLITE_INDEX_CONSTRAINT_EQ) {
            switch (c->iColumn) {
            case 1:
                key = 'G';
                generation = 1;
                break;
            case 0:
            case -1:
                key = 'I';
                identifier = 1;
                break;
            case 2:
                key = 'P';
                parent = 1;
                break;
            case 4:
                key = 'X';
                break;
            case 7:
                key = 'K';
                break;
            case 14:
                key = 'O';
                break;
            case 11:
                key = 'D';
                break;
            case 17:
                key = 'S';
                break;
            case 18:
                key = 'T';
                break;
            case 19:
                key = 'N';
                break;
            case 20:
                key = 'E';
                break;
            }
        } else if (c->iColumn == 2 && c->op == SQLITE_INDEX_CONSTRAINT_ISNULL) {
            key = 'R';
            parent = 1;
        } else if ((c->iColumn == 0 || c->iColumn == -1) && c->op == SQLITE_INDEX_CONSTRAINT_GT)
            key = 'g';
        else if ((c->iColumn == 0 || c->iColumn == -1) && c->op == SQLITE_INDEX_CONSTRAINT_GE)
            key = 'j';
        if (key) {
            constraints[length++] = key;
            info->aConstraintUsage[i].omit = 1;
            if (key != 'R')
                info->aConstraintUsage[i].argvIndex = argument++;
        }
    }
    constraints[length] = 0;
    int order = parent ? 0 : -1;
    if (info->nOrderBy == 1 && info->aOrderBy[0].iColumn == 0 && !info->aOrderBy[0].desc) {
        order = -1;
        info->orderByConsumed = 1;
    }
    if (info->nOrderBy == 2 && info->aOrderBy[1].iColumn == 0 && !info->aOrderBy[1].desc) {
        int column = info->aOrderBy[0].iColumn;
        if (column >= 9 && column <= 11 && info->aOrderBy[0].desc) {
            order = column - 9 + (parent ? 0 : 4);
            info->orderByConsumed = 1;
        } else if (column == 5 && !info->aOrderBy[0].desc && parent) {
            order = 3;
            info->orderByConsumed = 1;
        }
    }
    info->idxNum = order + 2;
    info->idxStr = sqlite3_mprintf("%s", constraints);
    info->needToFreeIdxStr = 1;
    info->estimatedCost = identifier ? 1 : generation && parent ? 10 : generation ? 10000 : 1e12;
    info->estimatedRows = identifier ? 1 : parent ? 200 : 100000;
    if (identifier)
        info->idxFlags = SQLITE_INDEX_SCAN_UNIQUE;
    return info->idxStr ? SQLITE_OK : SQLITE_NOMEM;
}
static int open_cursor(sqlite3_vtab *table, sqlite3_vtab_cursor **output) {
    Cursor *cursor = calloc(1, sizeof(*cursor));
    if (!cursor)
        return SQLITE_NOMEM;
    cursor->base.pVtab = table;
    ((Table *)table)->cursors++;
    *output = &cursor->base;
    return SQLITE_OK;
}
static int close_cursor(sqlite3_vtab_cursor *cursor) {
    ((Table *)cursor->pVtab)->cursors--;
    free((void *)((Cursor *)cursor)->seek_name);
    free(cursor);
    return SQLITE_OK;
}
static uint32_t current_index(Cursor *c) {
    return c->order < 0 ? (uint32_t)c->position : c->s->indexes[c->order][c->position];
}
static int eligible(Cursor *c, uint32_t index) {
    DLRecord *r = &c->s->records[index];
    int64_t id = c->s->header.first_id + index;
    return (!c->has_parent || r->parent == c->parent) && (!c->has_id || id == c->id) && id >= c->minimum_id &&
           (!c->has_kind || r->kind == c->kind) && (!c->has_owner || r->owner == c->owner) &&
           (!c->has_data || dl_total(r, 2) == c->data) &&
           (!c->has_issue || (r->disposition != 0 && r->disposition != DL_SKIP_FILESYSTEM) == c->issue);
}
static int seek_compare(Cursor *c, uint32_t index) {
    DLRecord *r = &c->s->records[index];
    int64_t id = c->s->header.first_id + index;
    if (c->order == 3) {
        size_t length;
        const char *name = dl_name(c->s, index, &length);
        if (!name)
            return -1;
        size_t common = length < (size_t)c->seek_name_length ? length : (size_t)c->seek_name_length;
        int result = memcmp(name, c->seek_name, common);
        if (result)
            return result;
        if (length != (size_t)c->seek_name_length)
            return length < (size_t)c->seek_name_length ? -1 : 1;
    } else {
        int order = c->order >= 4 ? c->order - 4 : c->order;
        int64_t value = dl_total(r, order);
        if (value != c->seek_value)
            return value > c->seek_value ? -1 : 1;
    }
    return id < c->seek_id ? -1 : id != c->seek_id;
}
static void advance(Cursor *c) {
    while (c->position < c->end) {
        // Mapped column values use SQLITE_TRANSIENT below; no SQLite value
        // may retain a borrowed mapping pointer across cursor advancement.
        if ((c->position & 65535) == 0) {
            c->recycle_error = dl_snapshot_recycle(c->s, 32 * 1024 * 1024);
            if (c->recycle_error) {
                c->eof = 1;
                return;
            }
        }
        uint32_t index = current_index(c);
        if (index >= c->s->header.count) {
            c->eof = 1;
            return;
        }
        if (eligible(c, index))
            return;
        c->position++;
    }
    c->eof = 1;
}
static uint64_t parent_bound(DLSnapshot *s, int order, uint32_t parent, int upper) {
    uint64_t low = 0, high = s->header.count;
    while (low < high) {
        uint64_t middle = low + (high - low) / 2;
        uint32_t value = s->records[s->indexes[order][middle]].parent;
        if (value < parent || (upper && value == parent))
            low = middle + 1;
        else
            high = middle;
    }
    return low;
}
static int find_path(DLSnapshot *s, const void *bytes, size_t length, uint32_t *result) {
    const char *path = bytes;
    for (uint32_t root = 0; root < s->header.roots_count; root++) {
        uint32_t index = s->header.roots[root].record;
        if (index >= s->header.count)
            return 0;
        DLRecord *record = &s->records[index];
        size_t consumed = record->name_length;
        if (consumed > length || memcmp(s->names + record->name_offset, path, consumed) ||
            (consumed < length && path[consumed] != '/' && consumed != 1))
            continue;
        while (consumed < length) {
            if (path[consumed] == '/')
                consumed++;
            size_t next = consumed;
            while (next < length && path[next] != '/')
                next++;
            uint64_t low = parent_bound(s, 3, index, 0), high = parent_bound(s, 3, index, 1);
            while (low < high) {
                uint64_t middle = low + (high - low) / 2;
                uint32_t candidate = s->indexes[3][middle];
                size_t size;
                const char *name = dl_name(s, candidate, &size);
                size_t common = size < next - consumed ? size : next - consumed;
                int comparison = memcmp(name, path + consumed, common);
                if (!comparison)
                    comparison = size < next - consumed ? -1 : size != next - consumed;
                if (comparison < 0)
                    low = middle + 1;
                else
                    high = middle;
            }
            if (low >= s->header.count)
                return 0;
            uint32_t candidate = s->indexes[3][low];
            size_t size;
            const char *name = dl_name(s, candidate, &size);
            if (s->records[candidate].parent != index || size != next - consumed || memcmp(name, path + consumed, size))
                return 0;
            index = candidate;
            consumed = next;
        }
        *result = index;
        return 1;
    }
    return 0;
}
static int filter_cursor(sqlite3_vtab_cursor *base, int idx, const char *keys, int argc, sqlite3_value **argv) {
    (void)argc;
    Cursor *c = (Cursor *)base;
    Table *table = (Table *)base->pVtab;
    free((void *)c->seek_name);
    memset((char *)c + sizeof(c->base), 0, sizeof(*c) - sizeof(c->base));
    c->order = idx - 2;
    int argument = 0;
    int64_t generation = 0;
    const void *path = NULL;
    int path_length = 0;
    for (const char *key = keys; key && *key; key++) {
        sqlite3_value *value = *key == 'R' ? NULL : argv[argument++];
        if (value && sqlite3_value_type(value) == SQLITE_NULL) {
            c->eof = 1;
            return SQLITE_OK;
        }
        switch (*key) {
        case 'G':
            generation = sqlite3_value_int64(value);
            break;
        case 'I':
            c->has_id = 1;
            c->id = sqlite3_value_int64(value);
            break;
        case 'P':
            c->has_parent = 1;
            c->parent_id = sqlite3_value_int64(value);
            break;
        case 'R':
            c->has_parent = 1;
            c->parent_is_null = 1;
            c->parent = DL_NO_PARENT;
            break;
        case 'K': {
            const char *kind = (const char *)sqlite3_value_text(value);
            c->has_kind = 1;
            c->kind = !strcmp(kind, "file")        ? DL_KIND_FILE
                      : !strcmp(kind, "directory") ? DL_KIND_DIR
                      : !strcmp(kind, "symlink")   ? DL_KIND_SYMLINK
                                                   : DL_KIND_OTHER;
            break;
        }
        case 'E':
            c->has_issue = 1;
            c->issue = sqlite3_value_int(value);
            break;
        case 'O':
            c->has_owner = 1;
            c->owner = sqlite3_value_int(value);
            break;
        case 'D':
            c->has_data = 1;
            c->data = sqlite3_value_int64(value);
            break;
        case 'X':
            path = sqlite3_value_blob(value);
            path_length = sqlite3_value_bytes(value);
            break;
        case 'g': {
            int64_t minimum = sqlite3_value_int64(value);
            if (minimum == INT64_MAX) {
                c->eof = 1;
                return SQLITE_OK;
            }
            c->minimum_id = minimum + 1;
            break;
        }
        case 'j':
            c->minimum_id = sqlite3_value_int64(value);
            break;
        case 'S':
            c->has_seek = 1;
            c->seek_value = sqlite3_value_int64(value);
            break;
        case 'T':
            c->seek_id = sqlite3_value_int64(value);
            break;
        case 'N':
            c->seek_name_length = sqlite3_value_bytes(value);
            {
                void *copy = c->seek_name_length ? malloc(c->seek_name_length) : NULL;
                if (!copy && c->seek_name_length)
                    return SQLITE_NOMEM;
                if (c->seek_name_length)
                    memcpy(copy, sqlite3_value_blob(value), c->seek_name_length);
                c->seek_name = copy;
            }
            break;
        }
    }
    int result = generation ? load(table, generation, &c->s) : c->has_id ? load_id(table, c->id, &c->s) : SQLITE_OK;
    if (result != SQLITE_OK)
        return result;
    if (!c->s) {
        c->eof = 1;
        return SQLITE_OK;
    }
    DLHeader *h = &c->s->header;
    if (c->has_parent && !c->parent_is_null) {
        // SQL identifiers are global; the native parent reference is local.
        int64_t parent_id = c->parent_id;
        if (parent_id < h->first_id || (uint64_t)(parent_id - h->first_id) >= h->count) {
            c->eof = 1;
            return SQLITE_OK;
        }
        c->parent = (uint32_t)(parent_id - h->first_id);
    }
    if (path) {
        uint32_t index;
        if (path_length <= 0 || !find_path(c->s, path, path_length, &index)) {
            c->eof = 1;
            return SQLITE_OK;
        }
        c->has_id = 1;
        c->id = h->first_id + index;
    }
    c->end = h->count;
    if (c->has_id) {
        if (c->id < h->first_id || (uint64_t)(c->id - h->first_id) >= h->count) {
            c->eof = 1;
            return SQLITE_OK;
        }
        c->order = -1;
        c->position = (uint64_t)(c->id - h->first_id);
        c->end = c->position + 1;
    } else if (c->has_parent && c->order >= 0 && c->order < 4) {
        c->position = parent_bound(c->s, c->order, c->parent, 0);
        c->end = parent_bound(c->s, c->order, c->parent, 1);
    } else if (c->order < 0 && c->minimum_id > h->first_id)
        c->position = (uint64_t)(c->minimum_id - h->first_id);
    if (c->has_seek && c->order >= 0) {
        uint64_t low = c->position, high = c->end;
        while (low < high) {
            uint64_t middle = low + (high - low) / 2;
            if (seek_compare(c, c->s->indexes[c->order][middle]) <= 0)
                low = middle + 1;
            else
                high = middle;
        }
        c->position = low;
    }
    advance(c);
    return c->recycle_error ? SQLITE_IOERR : SQLITE_OK;
}
static int next_cursor(sqlite3_vtab_cursor *base) {
    Cursor *c = (Cursor *)base;
    c->position++;
    advance(c);
    return c->recycle_error ? SQLITE_IOERR : SQLITE_OK;
}
static int eof_cursor(sqlite3_vtab_cursor *base) { return ((Cursor *)base)->eof; }
static int rowid_cursor(sqlite3_vtab_cursor *base, sqlite3_int64 *rowid) {
    Cursor *c = (Cursor *)base;
    *rowid = c->s->header.first_id + current_index(c);
    return SQLITE_OK;
}
static int column_cursor(sqlite3_vtab_cursor *base, sqlite3_context *context, int column) {
    Cursor *c = (Cursor *)base;
    uint32_t index = current_index(c);
    DLSnapshot *s = c->s;
    DLRecord *r = &s->records[index];
    int64_t id = s->header.first_id + index;
    switch (column) {
    case 0:
        sqlite3_result_int64(context, id);
        break;
    case 1:
        sqlite3_result_int64(context, s->header.generation);
        break;
    case 2:
        if (r->parent == DL_NO_PARENT)
            sqlite3_result_null(context);
        else
            sqlite3_result_int64(context, s->header.first_id + r->parent);
        break;
    case 3:
        sqlite3_result_int(context, r->depth);
        break;
    case 4: {
        char path[DL_PATH_CAP];
        int length = dl_path(s, index, path, sizeof(path));
        if (length < 0)
            return SQLITE_CORRUPT;
        sqlite3_result_blob(context, path, length, SQLITE_TRANSIENT);
        break;
    }
    case 5:
    case 6: {
        size_t length;
        const char *name = dl_name(s, index, &length);
        if (!name)
            return SQLITE_CORRUPT;
        if (column == 5)
            sqlite3_result_blob(context, name, (int)length, SQLITE_TRANSIENT);
        else
            sqlite3_result_text(context, name, (int)length, SQLITE_TRANSIENT);
        break;
    }
    case 7:
        sqlite3_result_text(context,
                            r->kind == DL_KIND_FILE      ? "file"
                            : r->kind == DL_KIND_DIR     ? "directory"
                            : r->kind == DL_KIND_SYMLINK ? "symlink"
                                                         : "other",
                            -1, SQLITE_STATIC);
        break;
    case 8: {
        if (!(r->valid & 1))
            sqlite3_result_null(context);
        else {
            char object[64];
            snprintf(object, sizeof(object), "%lld:%llu", r->device, r->inode);
            sqlite3_result_text(context, object, -1, SQLITE_TRANSIENT);
        }
        break;
    }
    case 9:
        sqlite3_result_int64(context, dl_total(r, 0));
        break;
    case 10:
        sqlite3_result_int64(context, dl_total(r, 1));
        break;
    case 11:
        sqlite3_result_int64(context, dl_total(r, 2));
        break;
    case 12:
        sqlite3_result_int64(context, r->file_count);
        break;
    case 13:
        sqlite3_result_int64(context, r->unknown_count);
        break;
    case 14:
        sqlite3_result_int(context, r->owner);
        break;
    case 15: {
        char path[DL_PATH_CAP];
        int length = dl_path(s, index, path, sizeof(path));
        if (length < 0 || r->root >= s->header.roots_count)
            return SQLITE_CORRUPT;
        size_t size = sizeof(DLRow) + (size_t)length;
        DLRow *row = calloc(1, size);
        if (!row)
            return SQLITE_NOMEM;
        row->magic = DL_ROW_MAGIC;
        row->id = id;
        row->generation = s->header.generation;
        row->parent_id = r->parent == DL_NO_PARENT ? 0 : s->header.first_id + r->parent;
        row->record = *r;
        row->path_length = (uint32_t)length;
        const uint8_t *u = s->header.roots[r->root].uuid;
        snprintf(row->volume_uuid, sizeof(row->volume_uuid),
                 "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X", u[0], u[1], u[2], u[3], u[4],
                 u[5], u[6], u[7], u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15]);
        const char *filesystem = r->disposition == DL_SKIP_FILESYSTEM ? NULL : dl_root_filesystem(s, r->root);
        if (filesystem)
            strlcpy(row->filesystem, filesystem, sizeof(row->filesystem));
        memcpy((char *)row + sizeof(*row), path, (size_t)length);
        sqlite3_result_blob(context, row, (int)size, free);
        break;
    }
    case 20:
        sqlite3_result_int(context, r->disposition != 0 && r->disposition != DL_SKIP_FILESYSTEM);
        break;
    case 16: {
        const char *filesystem = r->disposition == DL_SKIP_FILESYSTEM ? NULL : dl_root_filesystem(s, r->root);
        if (filesystem)
            sqlite3_result_text(context, filesystem, -1, SQLITE_TRANSIENT);
        else
            sqlite3_result_null(context);
        break;
    }
    default:
        sqlite3_result_null(context);
    }
    return SQLITE_OK;
}
static sqlite3_module module = {.iVersion = 1,
                                .xConnect = connect_table,
                                .xBestIndex = best_index,
                                .xDisconnect = disconnect_table,
                                .xOpen = open_cursor,
                                .xClose = close_cursor,
                                .xFilter = filter_cursor,
                                .xNext = next_cursor,
                                .xEof = eof_cursor,
                                .xColumn = column_cursor,
                                .xRowid = rowid_cursor};
static void forget_generation(sqlite3_context *result, int count, sqlite3_value **arguments) {
    (void)count;
    Context *context = sqlite3_user_data(result);
    for (Table *table = context->tables; table; table = table->next) {
        if (table->cursors) {
            sqlite3_result_error_code(result, SQLITE_BUSY);
            return;
        }
    }
    int64_t generation = sqlite3_value_int64(arguments[0]);
    for (Table *table = context->tables; table; table = table->next) {
        Map **link = &table->maps;
        while (*link) {
            Map *map = *link;
            if (map->snapshot.header.generation == generation) {
                *link = map->next;
                dl_snapshot_close(&map->snapshot);
                free(map);
            } else
                link = &map->next;
        }
    }
    sqlite3_result_int(result, 1);
}
int dl_register(sqlite3 *connection, const char *directory) {
    Context *context = calloc(1, sizeof(*context));
    if (!context)
        return SQLITE_NOMEM;
    context->directory = strdup(directory);
    if (!context->directory) {
        free(context);
        return SQLITE_NOMEM;
    }
    context->references = 1;
    int error = sqlite3_create_module_v2(connection, "dirlume_native", &module, context, release_context);
    if (error != SQLITE_OK)
        return error;
    context->references++;
    return sqlite3_create_function_v2(connection, "dirlume_forget", 1, SQLITE_UTF8 | SQLITE_DIRECTONLY, context,
                                      forget_generation, NULL, NULL, release_context);
}
