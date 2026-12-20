#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Compile and run the disposable SP-001 probe; never changes real backup policy."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
WORK = ROOT / ".work"


def run(args: list[str], *, timeout: int = 60) -> subprocess.CompletedProcess[str]:
    return subprocess.run(args, check=True, capture_output=True, text=True, timeout=timeout)


def redacted(text: str) -> str:
    text = text.replace(str(ROOT), "<SPIKE>").replace(str(Path.home()), "<HOME>")
    return re.sub(r"/Volumes/[^\r\n]+", "<VOLUME_PATH>", text)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "evidence" / "observations.json")
    parser.add_argument("--skip-launch-services", action="store_true")
    args = parser.parse_args()
    WORK.mkdir(exist_ok=True)
    executable = WORK / "probe"
    run(["/usr/bin/xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos27.0", str(ROOT / "Probe.swift"), "-o", str(executable)])
    app = WORK / "DirlumeAccessProbe.app"
    app_executable = app / "Contents" / "MacOS" / "DirlumeAccessProbe"
    app_executable.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(executable, app_executable)
    info = {
        "CFBundleExecutable": "DirlumeAccessProbe",
        "CFBundleIdentifier": "org.dirlume.spike.access-probe",
        "CFBundleName": "Dirlume Access Probe",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "LSMinimumSystemVersion": "27.0",
        "LSUIElement": True,
        "NSHighResolutionCapable": True,
    }
    with (app / "Contents" / "Info.plist").open("wb") as stream:
        plistlib.dump(info, stream)
    run(["/usr/bin/codesign", "--force", "--sign", "-", "--options", "runtime", "--timestamp=none", str(app)])
    verify = run(["/usr/bin/codesign", "--verify", "--strict", str(app)])
    sign_info = run(["/usr/bin/codesign", "-d", "--verbose=4", str(app)])
    identity_check = run(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"])
    report: dict = {
        "schemaVersion": 1,
        "sourceSHA256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in ["Probe.swift", "run.py"]},
        "environment": {
            "macOS": run(["/usr/bin/sw_vers", "-productVersion"]).stdout.strip(),
            "build": run(["/usr/bin/sw_vers", "-buildVersion"]).stdout.strip(),
            "architecture": run(["/usr/bin/uname", "-m"]).stdout.strip(),
            "swift": run(["/usr/bin/xcrun", "swiftc", "--version"]).stdout.strip(),
            "xcode": run(["/usr/bin/xcodebuild", "-version"]).stdout.strip(),
            "effectiveUIDIsRoot": os.geteuid() == 0,
            "signing": "ad-hoc with hardened runtime",
            "codesignVerifyExitCode": verify.returncode,
            "signatureIsAdhoc": "Signature=adhoc" in sign_info.stderr,
            "developerIDApplicationIdentityAvailable": "Developer ID Application:" in identity_check.stdout,
            "appleDevelopmentIdentityAvailable": "Apple Development:" in identity_check.stdout,
            "FDAState": "not established; no permission settings inspected or changed",
        },
        "runs": [],
    }
    modes = [("cli-linked", [str(executable)]), ("app-direct", [str(app_executable)])]
    if not args.skip_launch_services:
        modes.append(("app-launch-services", ["/usr/bin/open", "-n", "-W", str(app), "--args"]))
    for mode, launcher in modes:
        fixture = WORK / (mode + "-fixture")
        output = WORK / (mode + ".json")
        if fixture.exists():
            raise RuntimeError("Previous fixture remains; inspect before deleting: " + redacted(str(fixture)))
        output.unlink(missing_ok=True)
        try:
            result = run(launcher + ["--fixture", str(fixture), "--output", str(output), "--mode", mode], timeout=75)
            observed = json.loads(output.read_text())
            observed["launcherExitCode"] = result.returncode
            report["runs"].append(observed)
        except (subprocess.SubprocessError, OSError, ValueError) as error:
            report["runs"].append({"mode": mode, "failed": True, "error": redacted(str(error))})
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    print(json.dumps({"evidence": redacted(str(args.output)), "runs": len(report["runs"]), "failedRuns": sum(bool(item.get("failed")) for item in report["runs"])}))
    if any(item.get("failed") for item in report["runs"]):
        sys.exit(1)


if __name__ == "__main__":
    main()
