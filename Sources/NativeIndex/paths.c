// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "internal.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <unistd.h>

int dl_open_parent(const char *path, int *parent, const char **name) {
    const char *slash = strrchr(path, '/');
    if (!slash || !slash[1])
        return EINVAL;
    char *directory = strndup(path, slash == path ? 1 : (size_t)(slash - path));
    if (!directory)
        return ENOMEM;
    int fd = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC);
    int error = errno;
    free(directory);
    if (fd < 0)
        return error;
    *parent = fd;
    if (name)
        *name = slash + 1;
    return 0;
}

int dl_fsync_parent(const char *path) {
    int parent;
    int error = dl_open_parent(path, &parent, NULL);
    if (error)
        return error;
    if (fsync(parent))
        error = errno;
    close(parent);
    return error;
}

int dl_filesystem(int fd, char *name) {
    struct statfs filesystem;
    if (fstatfs(fd, &filesystem))
        return -1;
    if (name)
        strlcpy(name, filesystem.f_fstypename, DL_FILESYSTEM_NAME);
    return !strcmp(filesystem.f_fstypename, "apfs") && (filesystem.f_flags & MNT_LOCAL);
}

void dl_free_indexes(DLSnapshot *s) {
    for (int i = 0; i < DL_ORDERS; i++) {
        int alias = 0;
        for (int j = 0; j < i; j++)
            if (s->indexes[j] == s->indexes[i])
                alias = 1;
        if (!alias)
            free(s->indexes[i]);
    }
    memset(s->indexes, 0, sizeof(s->indexes));
}
