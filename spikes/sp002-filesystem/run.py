#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Compile and run SP-002; retain sanitized JSON, never generated fixtures."""
from pathlib import Path
import argparse
from datetime import datetime, timezone
import hashlib
import json
import platform
import statistics
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("--output", type=Path, default=SOURCE / "evidence" / "observations.json")
parser.add_argument("--temporary-parent", type=Path, help="Optional controlled test volume; a disposable subdirectory is created")
args = parser.parse_args()

def run(command, **kwargs):
    result = subprocess.run(command, capture_output=True, text=True, **kwargs)
    if result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}): {result.stderr}")
    return result

with tempfile.TemporaryDirectory(prefix="dirlume-sp002-", dir=args.temporary_parent) as temporary:
    work = Path(temporary)
    swift = work / "probe"
    bulk = work / "bulk"
    run(["xcrun", "swiftc", "-O", "-swift-version", "6", str(SOURCE / "Probe.swift"), "-o", str(swift)])
    run(["xcrun", "clang", "-O2", "-Wall", "-Wextra", str(SOURCE / "bulk_scan.c"), "-o", str(bulk)])
    try:
        observations = json.loads(run([str(swift), str(work)]).stdout)
        compression_source = work / "fixture" / "compression-source.bin"
        compression_target = work / "fixture" / "compression-target.bin"
        compression_source.write_bytes(b"A" * (1024 * 1024))
        compression = subprocess.run(
            ["/usr/bin/ditto", "--hfsCompression", str(compression_source), str(compression_target)],
            capture_output=True, text=True,
        )
        observations["compression_probe"] = {
            "command": "ditto --hfsCompression",
            "exit": compression.returncode,
            "error": compression.stderr.replace(str(work), "<temporary>").strip(),
            "target": json.loads(run([str(swift), str(work), "--observe", "fixture/compression-target.bin"]).stdout) if compression_target.exists() else None,
        }
        denied = work / "fixture" / "denied"
        denied.chmod(0)
        bulk_fixture = subprocess.run([str(bulk), str(work / "fixture"), "--rows"], capture_output=True, text=True)
        observations["bulk_fixture_exit"] = bulk_fixture.returncode
        observations["bulk_fixture"] = json.loads(bulk_fixture.stdout)
        denied.chmod(0o700)
        measurements = []
        for trial in range(5):
            foundation_posix = json.loads(run([str(swift), str(work), "--benchmark"]).stdout)
            bulk_trial = json.loads(run([str(bulk), str(work / "benchmark")]).stdout)
            measurements.append({"trial": trial + 1, **foundation_posix, "bulk": bulk_trial})
        observations["benchmarks"] = measurements
        observations["benchmark_medians_seconds"] = {
            method: statistics.median(row[method]["seconds"] for row in measurements)
            for method in ("foundation", "posix", "bulk")
        }
        observations["toolchain"] = run(["swift", "--version"]).stdout.strip()
        observations["kernel_architecture"] = platform.machine()
        observations["hardware_model"] = run(["sysctl", "-n", "hw.model"]).stdout.strip()
        observations["memory_bytes"] = int(run(["sysctl", "-n", "hw.memsize"]).stdout.strip())
        observations["sdk_version"] = run(["xcrun", "--show-sdk-version"]).stdout.strip()
        observations["collected_at"] = datetime.now(timezone.utc).isoformat()
        observations["harness_sha256"] = {
            name: hashlib.sha256((SOURCE / name).read_bytes()).hexdigest()
            for name in ("Probe.swift", "bulk_scan.c", "run.py", "verify.py")
        }
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(observations, indent=2, ensure_ascii=False, sort_keys=True) + "\n")
        print(json.dumps({
            "metadata_cases": len(observations["metadata"]),
            "foundation_paths": len(observations["foundation_enumeration"]["paths"]),
            "foundation_errors": observations["foundation_enumeration"]["errors"],
            "bulk_errors": observations["bulk_fixture"]["errors"],
            "benchmark_medians_seconds": observations["benchmark_medians_seconds"],
            "output": str(args.output.relative_to(SOURCE)) if args.output.is_relative_to(SOURCE) else "selected output"
        }, indent=2))
    finally:
        denied = work / "fixture" / "denied"
        if denied.exists():
            denied.chmod(0o700)
