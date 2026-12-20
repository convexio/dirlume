#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Read-only Spotlight observations on disposable folders; never infer privacy policy."""
import argparse
import datetime
import json
import platform
import plistlib
import subprocess
import tempfile
import uuid
from pathlib import Path


def run(argv):
    try:
        result = subprocess.run(argv, capture_output=True, text=True, timeout=5, check=False)
        return {"exit": result.returncode, "stdout": result.stdout.strip(), "stderr": result.stderr.strip()}
    except (OSError, subprocess.TimeoutExpired) as error:
        return {"exit": None, "stdout": "", "stderr": type(error).__name__}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parent.parent
    pane = Path("/System/Library/ExtensionKit/Extensions/SpotlightPreferenceExtension.appex/Contents/Info.plist")
    result = {
        "schemaVersion": 1,
        "collectedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "os": platform.platform(),
        "scope": "Owned disposable fixtures only; no Search Privacy or volume indexing changes",
        "settingsPane": {},
        "searchSamples": [],
    }
    if pane.is_file():
        with pane.open("rb") as stream:
            result["settingsPane"]["bundleIdentifier"] = plistlib.load(stream).get("CFBundleIdentifier")
    volume = run(["/usr/bin/mdutil", "-s", "/"])
    volume["scope"] = "/ (volume status only)"
    volume["folderPolicyProven"] = False
    result["volumeStatus"] = volume
    # Visible repository child avoids intentionally hidden .build and /private/tmp.
    # No mdimport, index reset, privacy preference writes, or waiting for index completion.
    with tempfile.TemporaryDirectory(prefix="Dirlume-Spotlight-Probe-", dir=repo) as owned:
        for name in ["ordinary-cache", "hidden-cache", ".hidden-cache", "cache.noindex"]:
            scope = Path(owned) / name
            scope.mkdir(mode=0o700)
            filename = "dirlume-probe-" + uuid.uuid4().hex + ".txt"
            (scope / filename).write_text("Owned disposable Spotlight visibility probe.\n")
            query = run(["/usr/bin/mdfind", "-onlyin", str(scope), 'kMDItemFSName == "' + filename + '"'])
            result["searchSamples"].append({
                "scope": name, "exit": query["exit"],
                "results": len(query["stdout"].splitlines()) if query["stdout"] else 0,
                "stderr": query["stderr"], "exclusionStatus": "unknown",
            })
    control = result["searchSamples"][0]
    result["indexedControlEstablished"] = control["exit"] == 0 and control["results"] > 0
    result["conclusion"] = (
        "Query visibility is not a Search Privacy policy reader; zero matches never verify exclusion. "
        "Naming signals are conservative suggestion filters only."
    )
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
