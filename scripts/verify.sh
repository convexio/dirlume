#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./scripts/check-native-safety.sh
swift test --scratch-path .build/check

# CLI checks on owned temporary fixtures; they reuse the debug test build.
swift build --scratch-path .build/check --product dirlume-cli
cli="$(swift build --scratch-path .build/check --show-bin-path)/dirlume-cli"
python3 -I scripts/check-cli-inspection.py --binary "$cli"

# Bytecode recognition is pinned to CPython 3.12–3.15; use every supported runtime found.
set --
for version in 3.12 3.13 3.14 3.15; do
    if runtime=$(command -v "python$version") && "$runtime" -I -S -c '' >/dev/null 2>&1; then
        set -- "$@" --python "$runtime"
    fi
done
if [ "$#" -eq 0 ]; then
    printf 'No supported CPython runtime (3.12–3.15) found for check-python-classification.py\n' >&2
    exit 1
fi
python3 -I scripts/check-python-classification.py --binary "$cli" --output .build/check/python-classification.json "$@" >/dev/null
printf 'Python bytecode recognition: %s runtime(s) passed\n' "$(($# / 2))"
