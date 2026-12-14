#!/usr/bin/env python3
"""Measure disposable filesystem images and an actual restic mount boundary."""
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
    parser.add_argument("--restic", default=shutil.which("restic"))
    args = parser.parse_args()
    if os.geteuid() == 0 or not args.restic:
        parser.error("Requires an ordinary user and installed restic")
    restic = Path(args.restic).resolve()
    # Preserve the actual HOME unchanged when present; never redirect it for fixtures.
    tool_env = {k: os.environ[k] for k in ["PATH", "LANG", "LC_CTYPE", "HOME"] if k in os.environ}
    version = subprocess.run([str(restic), "version"], check=True, capture_output=True, text=True, env=tool_env).stdout.strip()
    if not version.startswith("restic 0.19.1 "):
        parser.error("The recorded oracle baseline is restic 0.19.1")
    binary = WORK / "metadata"
    subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "6", "-target", "arm64-apple-macos27.0",
        str(ROOT / "Metadata.swift"), "-o", str(binary)], check=True, capture_output=True)
    report = {
        "schemaVersion": 1, "collectedAt": datetime.now(timezone.utc).isoformat(),
        "environment": {"OS": subprocess.run(["sw_vers"], check=True, capture_output=True, text=True).stdout.strip(),
            "architecture": platform.machine(), "privilege": "non-root",
            "restic": version, "resticSHA256": hashlib.sha256(restic.read_bytes()).hexdigest(),
            "compiler": subprocess.run(["xcrun", "swiftc", "--version"], check=True, capture_output=True, text=True).stdout.strip()},
        "sourcesSHA256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                          for name in ["Metadata.swift", "run.py"]},
        "filesystems": [],
        "unverified": ["cloud providers", "Developer ID/FDA lifecycle", "power loss",
                       "remote backends", "other restic versions", "all filesystem feature combinations"],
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
                    host = source / "host.txt"
                    inside = mount / "inside.txt"
                    host.write_text("host-data")
                    inside.write_text("mounted-data")
                    repo = temporary / "repository"
                    cache = temporary / "restic-cache"
                    cache.mkdir()
                    base = [str(restic), "--cache-dir", str(cache), "--insecure-no-password", "--repo", str(repo)]
                    command_records = []
                    env = dict(tool_env)

                    def run_restic(arguments):
                        result = subprocess.run(base + arguments, check=False, capture_output=True,
                                                text=True, timeout=120, env=env, cwd=temporary)
                        command_records.append({
                            "arguments": [x.replace(str(temporary), "<WORK>") for x in arguments],
                            "exit": result.returncode,
                            "stderr": result.stderr.replace(str(temporary), "<WORK>")})
                        if result.returncode != 0:
                            raise RuntimeError("Oracle command failed: " + json.dumps(command_records[-1]))
                        return result

                    run_restic(["init", "--json"])
                    comparisons = []
                    exclusions = []
                    for system in [".fseventsd", ".Spotlight-V100", ".Trashes", ".DocumentRevisions-V100"]:
                        exclusions.extend(["--exclude", str(mount / system)])
                    for name, options, sources in [
                        ("ordinary", [], [source]),
                        ("one-filesystem", ["--one-file-system"], [source]),
                        ("explicit-second-source", ["--one-file-system"], [source, mount]),
                    ]:
                        backed_up = run_restic(["backup", "--json", "--force", "--host", "dirlume-mount-fixture",
                            "--tag", name] + exclusions + options + [str(p) for p in sources])
                        messages = [json.loads(line) for line in backed_up.stdout.splitlines()]
                        snapshot = next(item["snapshot_id"] for item in reversed(messages) if item.get("message_type") == "summary")
                        listing = run_restic(["ls", "--json", "--recursive", snapshot])
                        nodes = [json.loads(line) for line in listing.stdout.splitlines()]
                        files = {item["path"] for item in nodes if item.get("type") == "file"}
                        comparisons.append({
                            "case": name, "hostPresent": str(host) in files,
                            "mountedPresent": str(inside) in files,
                            "regularFileCount": len(files), "snapshotID": snapshot,
                            "allListedPathsWithinSource": all(p == str(source) or p.startswith(str(source) + "/") for p in files)})
                    report["resticBoundary"] = {
                        "differentDevices": os.stat(source).st_dev != os.stat(mount).st_dev,
                        "imageBackingStoreOnSourceDevice": os.stat(image).st_dev == os.stat(source).st_dev,
                        "mountedFilesystem": personality,
                        "cases": comparisons, "commands": command_records,
                        "environment": "allowlisted locale/PATH; existing HOME preserved unchanged when present; explicit owned cache-dir; no inherited RESTIC settings",
                        "explicitCacheDirectory": "--cache-dir" in base and base[base.index("--cache-dir") + 1] == str(cache),
                        "cacheDirectoryWithinFixture": cache.is_relative_to(temporary),
                        "homeOverridden": env.get("HOME") != os.environ.get("HOME"),
                        "homePresentAtLaunch": "HOME" in os.environ,
                        "globalArguments": [x.replace(str(temporary), "<WORK>") for x in base[1:]],
                        "systemVolumeMetadataExplicitlyExcluded": [".fseventsd", ".Spotlight-V100", ".Trashes", ".DocumentRevisions-V100"],
                    }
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
    print(json.dumps({"filesystems": len(report["filesystems"]), "resticCases": len(report.get("resticBoundary", {}).get("cases", [])),
                      "cleanup": report["ownedImagesDetached"]}))


if __name__ == "__main__":
    main()
