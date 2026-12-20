#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Read-only host cache/temp probe. Private paths stay in the chosen output directory.

--scan also measures the four cache/temp locations and available bound tool caches,
writing a dedicated index outside those roots. No cleanup, settings or tool commands run.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", default=".build/app/out/Products/Release/dirlume-cli")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--scan", action="store_true")
    args = parser.parse_args()
    binary = str(Path(args.binary).resolve())
    home = Path.home()
    temporary = Path(os.path.realpath(subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()))
    cases = [
        ("go.build", home / "Library/Caches/go-build", "go.build"),
        ("go.modules", home / "go/pkg/mod/cache/download", "go.modules"),
        ("gradle.downloads", home / ".gradle/caches/modules-2/files-2.1", "gradle.downloads"),
        ("maven.repository", home / ".m2/repository", "maven.repository"),
        ("pip.download", home / "Library/Caches/pip/http-v2", "pip.download"),
        ("app.chrome.cache", home / "Library/Caches/Google/Chrome/Default/Cache", "app.chrome.cache"),
        ("chrome-system-cache", home / "Library/Caches/Google/Chrome/System Profile/Cache", "app.chrome.cache"),
        ("npm.download", home / ".npm/_cacache", "npm.download"),
        ("cargo.registry", home / ".cargo/registry/cache", "cargo.registry"),
        ("pnpm.store", home / "Library/pnpm/store", "pnpm.store"),
        ("uv.cache", home / ".cache/uv", "uv.cache"),
        ("playwright.browsers", home / "Library/Caches/ms-playwright", "playwright.browsers"),
        ("homebrew.downloads", home / "Library/Caches/Homebrew/downloads", "homebrew.downloads"),
        ("xdg-root", home / ".cache", None),
        ("macos-caches", home / "Library/Caches", None),
        ("system-temp", Path("/private/tmp"), None),
        ("user-temp", temporary, None),
        ("chrome-profile-control", home / "Library/Caches/Google/Chrome/Default", "app.chrome.cache"),
        ("cargo-home-control", home / ".cargo", "cargo.registry"),
        ("gradle-home-control", home / ".gradle", None),
        ("maven-home-control", home / ".m2", None),
        ("go-module-tree-control", home / "go/pkg/mod", None),
    ]
    cases = [(label, path, rule) for label, path, rule in cases if path.is_dir() and not path.is_symlink()]
    roots = [home / ".cache", home / "Library/Caches", Path("/private/tmp"), temporary]
    roots += [path for label, path, rule in cases if rule and not label.endswith("-control")]
    roots = sorted(set(p.resolve() for p in roots if p.is_dir()), key=lambda p: (len(p.parts), str(p)))
    selected = []
    for root in roots:
        if not any(root.is_relative_to(parent) for parent in selected):
            selected.append(root)
    output = args.output.resolve()
    if any(output.is_relative_to(root) for root in selected):
        parser.error("Choose an output directory outside the inspected cache/temp roots")
    output.mkdir(parents=True, exist_ok=True, mode=0o700)
    results = []
    for label, path, rule in cases:
        for bound in ([False, True] if rule else [False]):
            command = [binary, "inspect"]
            if bound:
                command += ["--bind-cache", rule + "=" + str(path)]
            started = time.monotonic()
            result = subprocess.run(command + [str(path)], capture_output=True, text=True, timeout=30)
            results.append({"label": label, "bound": bound, "exit": result.returncode,
                            "seconds": time.monotonic() - started,
                            "inspection": json.loads(result.stdout) if not result.returncode else None,
                            "error": result.stderr.strip() or None})
    (output / "inspections.json").write_text(json.dumps(results, indent=2) + "\n")
    summary = {"collectedAt": datetime.now(timezone.utc).isoformat(),
               "binarySHA256": hashlib.sha256(Path(binary).read_bytes()).hexdigest(),
               "cases": len(cases), "inspections": len(results),
               "recognizedAutomaticRoles": sorted(r["label"] for r in results if not r["bound"] and
                                                 r["inspection"] and r["inspection"]["classifications"]),
               "recognizedBoundRoles": sorted(r["label"] for r in results if r["bound"] and
                                             r["inspection"] and r["inspection"]["classifications"]),
               "automaticCleanupLocations": sorted(r["label"] for r in results if not r["bound"] and
                                                  r["inspection"] and r["inspection"]["cleanupCandidate"]),
               "automaticApplicationStateLocations": sorted(r["label"] for r in results if not r["bound"] and
                                                           r["inspection"] and any(c["category"] == "application_state" for c in r["inspection"]["classifications"])),
               "automaticToolManagedLocations": sorted(r["label"] for r in results if not r["bound"] and
                                                       r["inspection"] and r["inspection"].get("toolManaged")),
               "inspectionErrors": sum(r["exit"] != 0 for r in results), "cleanupExecuted": False}
    if args.scan:
        started = time.monotonic()
        with (output / "scan.json").open("w") as stdout, (output / "scan.log").open("w") as stderr:
            result = subprocess.run([binary, "scan", "--database", str(output / "index.sqlite"),
                                     "-x", "-t", "12", "--progress", *map(str, selected)],
                                    stdout=stdout, stderr=stderr, timeout=300)
        summary["scanSeconds"] = time.monotonic() - started
        summary["scanExit"] = result.returncode
        if not result.returncode:
            scan = json.loads((output / "scan.json").read_text())
            summary["scan"] = {key: scan[key] for key in ("entries", "errors", "state", "statistics")}
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))
    if summary["inspectionErrors"] or summary.get("scanExit", 0):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
