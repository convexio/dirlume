#!/bin/sh
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

set -eu
cd "$(dirname "$0")/.."
# Override for concurrent checkouts/agents: NATIVE_SAFETY_DIR=.build/other-native-safety
out="${NATIVE_SAFETY_DIR:-.build/native-safety}"
mkdir -p "$out"
sanitizer="${SANITIZER:-address,undefined}"
for test in safety checkpoint-crash checkpoint-format journal; do
    xcrun clang -O1 -g -fsanitize="$sanitizer" -fno-omit-frame-pointer \
        -I Sources/NativeIndex/include -I Sources/NativeIndex \
        "Tests/NativeIndexSafety/$test.c" Sources/NativeIndex/*.c -lsqlite3 \
        -o "$out/$test"
done
fixture=$(mktemp -d "$PWD/$out/fixture-XXXXXX")
trap 'rm -rf "$fixture"' EXIT HUP INT TERM
ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 TSAN_OPTIONS=halt_on_error=1:exitcode=66 "$out/safety" "$fixture"

ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 TSAN_OPTIONS=halt_on_error=1:exitcode=66 "$out/checkpoint-format" "$fixture"

case "$sanitizer" in
    *thread*)
        # Intentional process death cannot join workers. Exercise checkpoints with
        # cooperative cancellation under TSan so race AND thread-leak checks finish.
        TSAN_OPTIONS=halt_on_error=1:exitcode=66 "$out/checkpoint-crash" "$fixture/checkpoint-source" "$fixture/checkpoint.dls" --cancel
        DIRLUME_TEST_PORTABLE=1 TSAN_OPTIONS=halt_on_error=1:exitcode=66 "$out/checkpoint-crash" "$fixture/portable-source" "$fixture/portable.dls" --cancel
        ;;
    *)
        if ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 "$out/checkpoint-crash" "$fixture/checkpoint-source" "$fixture/checkpoint.dls"; then
            printf 'Checkpoint fixture failed to interrupt\n' >&2
            exit 1
        else
            result=$?
            [ "$result" -eq 77 ] || exit "$result"
        fi
        printf 'Native checkpoint: durable publication survived immediate process exit\n'
        ;;
esac
[ -f "$fixture/checkpoint.dls.checkpoint" ]

ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 TSAN_OPTIONS=halt_on_error=1:exitcode=66 "$out/checkpoint-crash" "$fixture/failure-source" "$fixture/failure.dls" --fail-checkpoint
DIRLUME_TEST_PORTABLE=1 ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 TSAN_OPTIONS=halt_on_error=1:exitcode=66 "$out/checkpoint-crash" "$fixture/portable-failure-source" "$fixture/portable-failure.dls" --fail-checkpoint

ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 TSAN_OPTIONS=halt_on_error=1:exitcode=66 "$out/journal" "$fixture"
