#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Measure filesystem metadata on disposable macOS disk images."""
from datetime import datetime, timezone
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
WORK = ROOT / ".work"
WORK.mkdir(exist_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "evidence/observations.json")
    args = parser.parse_args()
    if os.geteuid() == 0:
        parser.error("Requires an ordinary user")
    binary = WORK / "metadata"
    subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "6", "-target", "arm64-apple-macos27.0",
        str(ROOT / "Metadata.swift"), "-o", str(binary)], check=True, capture_output=True)
    report = {
        "schemaVersion": 1, "collectedAt": datetime.now(timezone.utc).isoformat(),
        "environment": {"OS": subprocess.run(["sw_vers"], check=True, capture_output=True, text=True).stdout.strip(),
            "architecture": platform.machine(), "privilege": "non-root",
            "compiler": subprocess.run(["xcrun", "swiftc", "--version"], check=True, capture_output=True, text=True).stdout.strip()},
        "sourcesSHA256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                          for name in ["Metadata.swift", "run.py"]},
        "filesystems": [],
        "unverified": ["cloud providers", "Developer ID/FDA lifecycle", "power loss",
                       "all filesystem feature combinations"],
    }
    temporary = Path(tempfile.mkdtemp(prefix="dirlume-continuation-", dir=WORK))
    active_mount = None
    try:
        source = temporary / "source"
        source.mkdir()
        mount = source / "mounted"
        mount.mkdir()
        for personality in ["Case-sensitive APFS", "Journaled HFS+", "ExFAT"]:
            image = temporary / (personality.replace(" ", "-").replace("+", "plus") + ".sparseimage")
            row = {"personality": personality}
            create = subprocess.run(["hdiutil", "create", "-size", "256m", "-type", "SPARSE",
                "-fs", personality, "-volname", "Dirlume-Continuation", "-quiet", str(image)],
                capture_output=True, timeout=30)
            row["imageCreationAttempts"] = [{"type": "SPARSE/default-layout", "exit": create.returncode,
                "stdout": create.stdout.decode(errors="replace").replace(str(temporary), "<WORK>"),
                "stderr": create.stderr.decode(errors="replace").replace(str(temporary), "<WORK>")}]
            if create.returncode != 0 and personality == "ExFAT":
                image = temporary / "ExFAT-MBR.dmg"
                create = subprocess.run(["hdiutil", "create", "-size", "256m", "-type", "UDIF",
                    "-layout", "MBRSPUD", "-fs", personality, "-volname", "Dirlume-Continuation",
                    "-quiet", str(image)], capture_output=True, timeout=30)
                row["imageCreationAttempts"].append({"type": "UDIF/MBRSPUD", "exit": create.returncode,
                    "stdout": create.stdout.decode(errors="replace").replace(str(temporary), "<WORK>"),
                    "stderr": create.stderr.decode(errors="replace").replace(str(temporary), "<WORK>")})
            row["imageCreateExit"] = create.returncode
            if create.returncode:
                row["imageCreateDiagnostic"] = create.stderr.decode(errors="replace").replace(str(temporary), "<WORK>")
                report["filesystems"].append(row)
                continue
            attach = subprocess.run(["hdiutil", "attach", "-nobrowse", "-mountpoint", str(mount), "-plist", str(image)],
                capture_output=True, timeout=30)
            row["attachExit"] = attach.returncode
            if attach.returncode:
                report["filesystems"].append(row)
                continue
            active_mount = mount
            try:
                if personality == "Case-sensitive APFS":
                    row["differentDevices"] = source.stat().st_dev != mount.stat().st_dev
                    row["imageBackingStoreOnSourceDevice"] = image.stat().st_dev == source.stat().st_dev
                raw = temporary / "metadata.json"
                subprocess.run([str(binary), str(mount / "Dirlume-Continuation-Fixture"), str(raw)],
                    check=True, capture_output=True, timeout=30)
                row["observations"] = json.loads(raw.read_text())
            finally:
                detach = subprocess.run(["hdiutil", "detach", "-quiet", str(mount)], capture_output=True, timeout=30)
                row["detachExit"] = detach.returncode
                if detach.returncode == 0:
                    active_mount = None
                else:
                    raise RuntimeError("Owned image did not detach; retained ignored work directory")
            report["filesystems"].append(row)
        report["ownedImagesDetached"] = active_mount is None
    finally:
        if active_mount is not None:
            detach = subprocess.run(["hdiutil", "detach", "-quiet", str(active_mount)], capture_output=True, timeout=30)
            if detach.returncode == 0:
                active_mount = None
        if active_mount is None:
            shutil.rmtree(temporary)
        else:
            raise RuntimeError("Owned image remains attached; inspect retained ignored work directory")
    text = json.dumps(report, indent=2, sort_keys=True) + "\n"
    assert "/Users/" not in text and "/Volumes/" not in text
    args.output.parent.mkdir(exist_ok=True, parents=True)
    args.output.write_text(text)
    print(json.dumps({"filesystems": len(report["filesystems"]), "cleanup": report["ownedImagesDetached"]}))


if __name__ == "__main__":
    main()
