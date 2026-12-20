#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Run disposable native action-safety probes; never empties or scans Trash."""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from datetime import datetime, timezone

ROOT = Path(__file__).resolve().parent
WORK = ROOT / ".work"
WORK.mkdir(exist_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "evidence" / "observations.json")
    args = parser.parse_args()
    if os.geteuid() == 0:
        raise SystemExit("This probe requires an ordinary user")
    executable = WORK / "probe"
    compile_result = subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "6",
        "-target", "arm64-apple-macos27.0", str(ROOT / "Probe.swift"), "-o", str(executable)],
        check=True, capture_output=True, text=True)
    report = {
        "schemaVersion": 1,
        "collectedAt": datetime.now(timezone.utc).isoformat(),
        "sourcesSHA256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                          for name in ["Probe.swift", "run.py"]},
        "environment": {
            "OS": subprocess.run(["sw_vers", "-productVersion"], check=True, capture_output=True, text=True).stdout.strip(),
            "build": subprocess.run(["sw_vers", "-buildVersion"], check=True, capture_output=True, text=True).stdout.strip(),
            "compiler": subprocess.run(["xcrun", "swiftc", "--version"], check=True, capture_output=True, text=True).stdout.strip(),
            "root": False,
            "scope": "newly created owned local APFS fixtures only",
        },
        "crashCases": [],
        "unverified": [
            "power loss / durable fsync guarantees", "cloud/FileProvider and remote Trash",
            "disconnect during native Trash", "hostile filesystem / privileged adversary",
            "complete resource-fork content contract (SP-007)",
        ],
    }
    temporary = Path(tempfile.mkdtemp(prefix="Dirlume-SP004-", dir=WORK))
    try:
        suite = temporary / "Dirlume-SP004-suite"
        raw = temporary / "suite.json"
        subprocess.run([str(executable), "--root", str(suite), "--output", str(raw)], check=True, timeout=60)
        report["suite"] = json.loads(raw.read_text())
        for phase in ["before-mutation", "after-staging", "after-mutation-before-result", "after-mutation-with-bookmark", "after-result-journal"]:
            case_root = temporary / ("Dirlume-SP004-" + phase)
            result = temporary / (phase + ".json")
            worker = subprocess.run([str(executable), "--mode", "crash", "--phase", phase,
                "--root", str(case_root), "--output", str(result)], timeout=30, capture_output=True)
            assert worker.returncode == -9, (phase, worker.returncode)
            subprocess.run([str(executable), "--mode", "reconcile", "--root", str(case_root),
                "--output", str(result)], check=True, timeout=30)
            observed = json.loads(result.read_text())
            observed["killPhase"] = phase
            observed["workerSignal"] = 9
            report["crashCases"].append(observed)
        report["ownedFixturesRecoveredBeforeCleanup"] = (
            report["suite"]["retainedTrashCount"] == 0
            and all(item["ownedTrashRecovered"] for item in report["crashCases"]))
    finally:
        # Recover only verified owned Trash objects before removing ephemeral oracle data,
        # even when a worker or bookmark-resolution experiment fails.
        cleanup_complete = True
        for journal in temporary.glob("Dirlume-SP004-*/journal.json"):
            cleaned = temporary / "cleanup-result.json"
            try:
                subprocess.run([str(executable), "--mode", "cleanup-only",
                    "--root", str(journal.parent), "--output", str(cleaned)],
                    check=True, capture_output=True, timeout=30)
                cleanup_complete &= json.loads(cleaned.read_text())["ownedTrashRecovered"]
            except (subprocess.SubprocessError, OSError, ValueError):
                cleanup_complete = False
        if cleanup_complete:
            shutil.rmtree(temporary)
        else:
            raise RuntimeError("Owned fixture recovery incomplete; inspect the retained ignored work directory")
    serialized = json.dumps(report, indent=2, sort_keys=True) + "\n"
    assert "/Users/" not in serialized and "/Volumes/" not in serialized and str(WORK) not in serialized
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(serialized)
    print(json.dumps({"records": len(report["suite"]["records"]), "crashCases": len(report["crashCases"]),
                      "cleanup": report["ownedFixturesRecoveredBeforeCleanup"]}))


if __name__ == "__main__":
    main()
