#!/bin/sh
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

# Invoke explicitly after completing the signed-app release gates.
set -eu
cd "$(dirname "$0")/.."
: "${SIGNING_IDENTITY:?Set an installed Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set an existing notarytool Keychain profile reference}"
./scripts/build-app.sh
archive="$PWD/.build/Dirlume-notarization.zip"
ditto -c -k --keepParent .build/Dirlume.app "$archive"
xcrun notarytool submit "$archive" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple .build/Dirlume.app
xcrun stapler validate .build/Dirlume.app
spctl --assess --type execute --verbose .build/Dirlume.app
