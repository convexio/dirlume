#!/bin/sh
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

set -eu
cd "$(dirname "$0")/.."

# Match literal commands and Python argv entries, leaving explanatory text alone.
binary="['\"]?([^[:space:]'\"]*/)?restic['\"]?"
prefix='(exec|command|env|sudo|if|then|!|[[:alnum:]_]+=[^[:space:]]+)'
if git grep -nE --not -e '^[[:space:]]*#' --and \( \
    -e '(^|[^[:alnum:]_])run_restic[[:space:]]*\(' \
    -e "(^|[$][(]|[;&|\`])[[:space:]]*($prefix[[:space:]]+)*$binary([[:space:];&|)]|$)" \
    -e "(^|[[(=,])[[:space:]]*['\"]([^'\"]*/)?restic['\"][[:space:]]*(,|[])]|$)" \
    -e "(subprocess[.][a-z_]+|os[.](system|popen))[[:space:]]*[(][[:space:]]*$binary[[:space:]]" \
    \) -- '*.py' '*.sh'; then
    echo "Restic commands belong in convexio/seponio." >&2
    exit 1
else
    test "$?" -eq 1
fi
