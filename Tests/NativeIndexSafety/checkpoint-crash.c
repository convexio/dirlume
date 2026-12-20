// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

#include "dirlume_native.h"
#include <assert.h>
#include <fcntl.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static int checkpoint_failure_reported;
static int progress(void *context, const DLStats *statistics, int stage, double elapsed, const char *const *paths,
                    size_t count) {
    (void)elapsed;
    (void)paths;
    (void)count;
    if (stage == 6)
        checkpoint_failure_reported = 1;
    if (context && *(int *)context == 2)
        return 0;
    // Stop at the first durable publication, which may validly contain only
    // the root. The separate format fixture verifies recovery with 10k records.
    if (stage == 5 && statistics->entries > 0) {
        if (context)
            return 1;
        _exit(77);
    }
    return 0;
}
int main(int argc, char **argv) {
    assert(argc == 3 || argc == 4);
    int mode = argc == 4 ? (!strcmp(argv[3], "--fail-checkpoint") ? 2 : 1) : 0;
    int cancel_after_checkpoint = mode == 1;
    assert(!mkdir(argv[1], 0700));
    // The first root batch contains a file. A recovery-only checkpoint can be
    // fast enough that adaptive backoff outlasts this small fixture's scan.
    char seed[4096];
    snprintf(seed, sizeof(seed), "%s/checkpoint-seed", argv[1]);
    int seed_fd = open(seed, O_WRONLY | O_CREAT | O_EXCL, 0600);
    assert(seed_fd >= 0);
    close(seed_fd);
    for (int i = 0; i < 20000; i++) {
        char path[4096];
        if (i < 100) {
            snprintf(path, sizeof(path), "%s/directory-%03d", argv[1], i);
            assert(!mkdir(path, 0700));
            continue;
        }
        snprintf(path, sizeof(path), "%s/directory-%03d/file-%05d", argv[1], i % 100, i);
        int fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0600);
        assert(fd >= 0);
        close(fd);
    }
    const char *roots[] = {argv[1]};
    DLStats statistics;
    if (mode == 2) {
        char conflict[4096];
        snprintf(conflict, sizeof(conflict), "%s.checkpoint-next", argv[2]);
        assert(!mkdir(conflict, 0700));
    }
    DLScanDiagnostics diagnostics;
    // DIRLUME_TEST_PORTABLE=1 exercises the readdir collector under the same checks.
    const char *portable = getenv("DIRLUME_TEST_PORTABLE");
    uint32_t flags = portable && !strcmp(portable, "1") ? DL_SCAN_PORTABLE : 0;
    int error = dl_scan(roots, 1, argv[2], 1, 1, 4, flags, 0.001, 0.0001, progress, mode ? &mode : NULL, &statistics,
                        &diagnostics);
    if (mode == 2) {
        assert(!error && statistics.finalized && !statistics.cancelled && statistics.files == 19901);
        assert(diagnostics.checkpoint_error && checkpoint_failure_reported);
        assert(!dl_snapshot_statistics(argv[2], 1, &statistics));
        puts("Checkpoint IO failure preserved completed scan and reported recovery warning");
        return 0;
    }
    if (cancel_after_checkpoint && !error && statistics.cancelled && !statistics.finalized) {
        puts("Native checkpoint: cancellation and complete worker teardown passed");
        return 0;
    }
    fprintf(stderr, "Expected checkpoint interruption, collector returned %d\n", error);
    return 1;
}
