#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Own an APFS sparse image for remount/snapshot capability experiments."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parent
output = SOURCE / "evidence" / "isolated-volume.json"

def run(command, check=True):
    result = subprocess.run(command, capture_output=True)
    if check and result.returncode:
        raise RuntimeError(result.stderr.decode(errors="replace"))
    return result

with tempfile.TemporaryDirectory(prefix="dirlume-sp002-volume-") as temporary:
    work = Path(temporary)
    image = work / "fixture.sparseimage"
    mount = work / "mount"
    mount.mkdir()
    probe = work / "probe"
    snapshot = work / "snapshot"
    run(["xcrun", "swiftc", "-O", "-swift-version", "6", str(SOURCE / "Probe.swift"), "-o", str(probe)])
    run(["xcrun", "clang", "-O2", "-Wall", "-Wextra", str(SOURCE / "snapshot_probe.c"), "-o", str(snapshot)])
    observations = {"scope": "Disposable 256 MiB APFS sparse image; no source-volume snapshot changes", "attached": False}
    created = run(["hdiutil", "create", "-size", "256m", "-type", "SPARSE", "-fs", "APFS", "-volname", "DirlumeSP002", "-quiet", str(image)], check=False)
    observations["image_creation_exit"] = created.returncode
    attached = False
    try:
        if created.returncode == 0:
            def attach():
                run(["hdiutil", "attach", "-nobrowse", "-mountpoint", str(mount), "-plist", str(image)])
            attach()
            attached = True
            observations["attached"] = True
            (mount / "identity.bin").write_bytes(b"identity")
            observe = lambda: json.loads(run([str(probe), str(mount), "--observe", "identity.bin"]).stdout)
            observations["before_remount"] = observe()
            observations["snapshot_capability"] = json.loads(run([str(snapshot), str(mount)]).stdout)
            run(["hdiutil", "detach", "-quiet", str(mount)])
            attached = False
            attach()
            attached = True
            observations["after_remount"] = observe()
        else:
            observations["image_creation_error"] = created.stderr.decode(errors="replace").strip()
    finally:
        if attached:
            run(["hdiutil", "detach", "-quiet", str(mount)])
            observations["detached"] = True
    observations["collected_at"] = datetime.now(timezone.utc).isoformat()
    observations["harness_sha256"] = {
        name: hashlib.sha256((SOURCE / name).read_bytes()).hexdigest()
        for name in ("Probe.swift", "snapshot_probe.c", "isolated_volume.py")
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(observations, indent=2, sort_keys=True) + "\n")
    print(json.dumps(observations, indent=2, sort_keys=True))
