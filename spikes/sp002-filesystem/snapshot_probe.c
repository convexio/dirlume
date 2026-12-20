// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

/* Only invoked by isolated_volume.py on its own temporary disk image. */
#include <sys/snapshot.h>
#include <sys/mount.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static unsigned long long available(int fd) {
    struct statfs s;
    if (fstatfs(fd, &s)) return 0;
    return (unsigned long long)s.f_bavail * s.f_bsize;
}
int main(int argc, char **argv) {
    if (argc != 2) return 64;
    int root = open(argv[1], O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (root < 0) return 1;
    unsigned long long before = available(root);
    int file = openat(root, "snapshot-fixture.bin", O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (file < 0) return 1;
    char bytes[4096];
    memset(bytes, 0x5a, sizeof(bytes));
    for (int i=0; i<4096; i++) if (write(file, bytes, sizeof(bytes)) != sizeof(bytes)) return 1;
    fsync(file); close(file);
    fsync(root);
    unsigned long long written = available(root);
    int created = fs_snapshot_create(root, "dirlume-sp002-fixture", 0);
    int create_error = created ? errno : 0;
    unlinkat(root, "snapshot-fixture.bin", 0);
    fsync(root);
    unsigned long long deleted = available(root);
    int removed = 0, remove_error = 0;
    if (!created) {
        removed = fs_snapshot_delete(root, "dirlume-sp002-fixture", 0);
        remove_error = removed ? errno : 0;
    }
    fsync(root);
    printf("{\"create_result\":%d,\"create_errno\":%d,\"delete_snapshot_attempted\":%s,\"delete_snapshot_result\":%d,\"delete_snapshot_errno\":%d,\"available_before\":%llu,\"available_after_write\":%llu,\"available_after_unlink\":%llu,\"available_after_snapshot_removal\":%llu}\n",
        created, create_error, created == 0 ? "true" : "false", removed, remove_error, before, written, deleted, available(root));
    close(root);
    return 0;
}
