#!/bin/sh
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

set -eu
cd "$(dirname "$0")/.."
configuration="${CONFIGURATION:-release}"
identity="${SIGNING_IDENTITY:--}"
swift build -c "$configuration" --scratch-path .build/app
binary_dir=$(swift build -c "$configuration" --scratch-path .build/app --show-bin-path)
bundle="$PWD/.build/Dirlume.app"
# This path contains only this script's generated application artifact.
if [ -d "$bundle" ]; then rm -rf "$bundle"; fi
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp App/Info.plist "$bundle/Contents/Info.plist"
cp App/compatibility.json "$bundle/Contents/Resources/compatibility.json"
cp "$binary_dir/Dirlume" "$bundle/Contents/MacOS/Dirlume"
cp LICENSE "$bundle/Contents/Resources/LICENSE"
for resources in "$binary_dir"/*.bundle; do
    [ ! -d "$resources" ] || cp -R "$resources" "$bundle/Contents/Resources/"
done
codesign --force --options runtime --sign "$identity" "$bundle"
codesign --verify --deep --strict "$bundle"
python3 - "$bundle" <<'PY'
import hashlib,json,platform,subprocess,sys
from pathlib import Path
b=Path(sys.argv[1]); manifest={'appVersion':'1.0.0','minimumMacOS':'15.0','architecture':'arm64','os':platform.platform(),'swift':subprocess.check_output(['swift','--version'],text=True).strip(),'files':{str(p.relative_to(b)):hashlib.sha256(p.read_bytes()).hexdigest() for p in b.rglob('*') if p.is_file()}}
(b.parent/'build-manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
PY
printf 'Built %s\n' "$bundle"
