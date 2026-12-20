#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Test stale selected paths after detaching a separately created APFS image."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import os
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
WORK = ROOT / ".work"
WORK.mkdir(exist_ok=True)
executable = WORK / "probe"
if not executable.exists():
    raise SystemExit("Run run.py first to compile the current probe")
report = {
    "schemaVersion": 1, "collectedAt": datetime.now(timezone.utc).isoformat(),
    "sourcesSHA256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                      for name in ["Probe.swift", "volume.py"]},
    "scope": "new disposable 256 MiB APFS image; no real volumes detached",
}
with tempfile.TemporaryDirectory(prefix="Dirlume-SP004-volume-", dir=WORK) as temporary:
    temporary = Path(temporary)
    image, mount = temporary / "fixture.sparseimage", temporary / "mount"
    mount.mkdir()
    create = subprocess.run(["hdiutil", "create", "-size", "256m", "-fs", "APFS", "-type", "SPARSE",
        "-volname", "Dirlume-SP004-Disposable", str(image)], capture_output=True, timeout=30)
    report["imageCreationExit"] = create.returncode
    attached = False
    try:
        if create.returncode == 0:
            attach = subprocess.run(["hdiutil", "attach", str(image), "-nobrowse", "-mountpoint", str(mount), "-plist"],
                capture_output=True, timeout=30)
            report["attachExit"] = attach.returncode
            attached = attach.returncode == 0
            if attached:
                baseline, result = temporary / "baseline.json", temporary / "result.json"
                scope = mount / "Dirlume-SP004-volume"
                subprocess.run([str(executable), "--mode", "volume-seed", "--root", str(scope),
                    "--output", str(baseline)], check=True, timeout=15)
                source = scope / "Dirlume-SP004-volume-target"
                destination = temporary / "cross-volume-stage"
                try:
                    os.rename(source, destination)
                    report["crossVolumeRenameErrno"] = 0
                    os.rename(destination, source)
                except OSError as error:
                    report["crossVolumeRenameErrno"] = error.errno
                report["crossVolumeSourcePreserved"] = source.read_text() == "reviewed"
                report["crossVolumeDestinationAbsent"] = not destination.exists()
                detach = subprocess.run(["hdiutil", "detach", str(mount)], capture_output=True, timeout=30)
                report["detachExit"] = detach.returncode
                if detach.returncode == 0:
                    attached = False
                    scope.mkdir(parents=True)
                    (scope / "Dirlume-SP004-volume-target").write_text("impostor")
                    subprocess.run([str(executable), "--mode", "volume-inspect", "--root", str(scope),
                        "--baseline", str(baseline), "--output", str(result)], check=True, timeout=15)
                    report["observation"] = json.loads(result.read_text())
    finally:
        if attached:
            detach = subprocess.run(["hdiutil", "detach", str(mount)], capture_output=True, timeout=30)
            report["cleanupDetachExit"] = detach.returncode
            attached = detach.returncode != 0
        report["ownedImageDetached"] = not attached
        if attached:
            raise RuntimeError("Owned image remains attached; inspect ignored work area before cleanup")
serialized = json.dumps(report, indent=2, sort_keys=True) + "\n"
assert "/Users/" not in serialized and "/Volumes/" not in serialized
output = ROOT / "evidence/volume.json"
output.parent.mkdir(exist_ok=True)
output.write_text(serialized)
print(json.dumps(report["observation"], sort_keys=True))
