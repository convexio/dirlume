#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Compare real filesystem scans on an owned, disposable warm-cache fixture."""
import argparse
import ctypes
import hashlib
import json
import pathlib
import platform
import shutil
import sqlite3
import statistics
import subprocess
import tempfile
import time


def main():
    repo = pathlib.Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=pathlib.Path, default=repo / ".build/app/out/Products/Release/dirlume-cli")
    parser.add_argument("--baseline-binary", type=pathlib.Path)
    parser.add_argument("--ncdu", default=shutil.which("ncdu"))
    parser.add_argument("--files", type=int, default=20000)
    parser.add_argument("--directories", type=int, default=200)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--file-bytes", type=int, default=1024)
    parser.add_argument("--shape", choices=["uniform", "mixed"], default="uniform")
    parser.add_argument("--measure-rss", action="store_true", help="Include /usr/bin/time wrapper overhead for both scanners")
    parser.add_argument("--output", type=pathlib.Path, default=repo / ".build/scan-benchmark.json")
    args = parser.parse_args()
    if not (1 <= args.files <= 1000000 and 1 <= args.directories <= args.files and 1 <= args.rounds <= 10 and 0 <= args.file_bytes <= 65536):
        parser.error("Use 1…1,000,000 files, 1…files directories and 1…10 rounds")
    args.binary = args.binary.resolve(strict=True)
    if args.baseline_binary:
        args.baseline_binary = args.baseline_binary.resolve(strict=True)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    runs = []
    binaries = {"dirlume": args.binary}
    if args.baseline_binary:
        binaries["dirlume-before"] = args.baseline_binary
    if args.ncdu:
        binaries["ncdu"] = pathlib.Path(args.ncdu).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="scan-benchmark-", dir=repo / ".build") as temporary:
        scratch = pathlib.Path(temporary)
        root = scratch / "fixture"
        root.mkdir()
        folders = [(root / ("group-%02d" % (i % 10)) if args.shape == "mixed" else root) / ("directory-%04d" % i) for i in range(args.directories)]
        directories = {root, *folders, *(folder.parent for folder in folders)}
        for folder in folders:
            folder.mkdir(parents=True, exist_ok=True)
        expected_data = 0
        previous = None
        previous_size = 0
        aliases = 0
        system = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True) if args.shape == "mixed" else None
        for i in range(args.files):
            name = ("über-🧪-" if args.shape == "mixed" and i % 17 == 0 else ".hidden-" if args.shape == "mixed" and i % 23 == 0 else "file-") + ("%06d.dat" % i)
            path = folders[i % len(folders)] / name
            size = (i * 7919) % 131072 if args.shape == "mixed" else args.file_bytes
            if args.shape == "mixed" and i > 0 and i % 101 == 0:
                path.hardlink_to(previous)
                aliases += 1
                size = previous_size
            else:
                if args.shape == "mixed":
                    with path.open("wb") as handle:
                        handle.truncate(size)
                else:
                    path.write_bytes(b"x" * size)
                expected_data += size
            if args.shape == "mixed" and i % 251 == 0:
                resource = b"resource-fork-fixture"
                if system.setxattr(str(path).encode(), b"com.apple.ResourceFork", resource, len(resource), 0, 0):
                    raise OSError(ctypes.get_errno(), "Create resource-fork fixture")
            previous, previous_size = path, size
            if args.files >= 100000 and (i+1) % 100000 == 0:
                print(json.dumps({"fixtureFilesCreated": i+1}), flush=True)
        for roundno in range(args.rounds):
            programs = [("dirlume-t1", 1), ("dirlume-t12", 12), ("dirlume-auto", 0)]
            if args.baseline_binary:
                programs.append(("dirlume-before", None))
            if args.ncdu:
                programs.extend([("ncdu-t1", 1), ("ncdu-t12", 12)])
            # Rotate order; all scans see a freshly created, warm fixture.
            programs = programs[roundno % len(programs):] + programs[:roundno % len(programs)]
            for name, workers in programs:
                database = scratch / ("%s-%s.sqlite" % (roundno, name))
                if name.startswith("ncdu"):
                    command = [str(binaries["ncdu"]), "--ignore-config", "-0", "-x", "-t", str(workers), "--quit-after-scan", str(root)]
                else:
                    binary = binaries["dirlume-before"] if workers is None else args.binary
                    command = [str(binary), "scan", "--database", str(database)]
                    if workers is not None:
                        command += ["-x", "-t", str(workers)]
                    command.append(str(root))
                started = time.perf_counter()
                if args.measure_rss:
                    command = ["/usr/bin/time", "-l", *command]
                result = subprocess.run(command, capture_output=True, text=True, timeout=120)
                elapsed = time.perf_counter() - started
                if result.returncode:
                    raise RuntimeError(name + ": " + result.stderr[-2000:])
                run = {"program": name, "round": roundno + 1, "seconds": elapsed}
                if args.measure_rss:
                    import re
                    match = re.search(r"(\d+)\s+maximum resident set size", result.stderr)
                    run["peakResidentBytes"] = int(match.group(1)) if match else None
                if not name.startswith("ncdu"):
                    session = json.loads(result.stdout)
                    if session["entries"] != args.files + len(directories) or session["errors"] or session["state"] != "completed":
                        raise RuntimeError("Incomplete fixture scan: " + name)
                    native_directory = pathlib.Path(str(database) + ".scans")
                    snapshot_bytes = sum(path.stat().st_size for path in native_directory.glob("*.dls")) if native_directory.exists() else 0
                    sqlite_bytes = sum(path.stat().st_size for path in [database, pathlib.Path(str(database)+"-wal"), pathlib.Path(str(database)+"-shm")] if path.exists())
                    run.update(entries=session["entries"], errors=session["errors"], state=session["state"], databaseBytes=database.stat().st_size, sqliteIncludingWALBytes=sqlite_bytes, snapshotBytes=snapshot_bytes, totalIndexBytes=sqlite_bytes + snapshot_bytes, configuration=session.get("configuration"))
                    with sqlite3.connect(database) as connection:
                        row = connection.execute("SELECT payload FROM entries WHERE parent IS NULL LIMIT 1").fetchone()
                    if row:
                        run["filesystem"] = json.loads(row[0]).get("filesystem", "unknown")
                    else:
                        # Read after timing: native snapshots are queried by the
                        # application's SQLite module, not Python's stock driver.
                        listing = subprocess.check_output([str(binary), "list", "--database", str(database)], text=True)
                        run["filesystem"] = json.loads(listing)[0].get("filesystem", "unknown")
                    if "statistics" in session:
                        totals = session["statistics"]
                        if totals["files"] != args.files or totals["dataBytes"] != expected_data or totals["uniqueFiles"] != args.files-aliases or not totals["totalsFinalized"]:
                            raise RuntimeError("Incorrect scan totals: " + name)
                runs.append(run)
                print(json.dumps(run), flush=True)
    source_paths = sorted(path for path in (repo / "Sources").rglob("*") if path.suffix in {".swift", ".c", ".h"}) + [repo / "Package.swift"]
    report = {
        "fixture": {"files": args.files, "directories": len(directories), "bytesPerFile": args.file_bytes if args.shape == "uniform" else "variable sparse lengths 0…131071", "expectedUniqueDataBytes": expected_data, "shape": args.shape, "cache": "warm; freshly created files; no cache purge", "specialCases": "Unicode/hidden names, two directory levels, hard links and resource forks; no cloud placeholders/mount boundaries" if args.shape == "mixed" else "No hard links, resource forks, cloud placeholders or mount boundaries"},
        "timeWrapperOverheadIncluded": args.measure_rss,
        "scope": "CLI scan wall time including process startup, fork-aware native measures/change tokens/placeholder flags, hard-link reconciliation, directory aggregation, browse indexes, checksummed durable snapshot publication and SQLite session persistence. Package/provider URL details are refreshed on inspection; non-APFS roots use the portable readdir mode of the same collector. ncdu scans into memory. No graphical UI or content analysis. This is not a home-directory or cold-cache acceptance benchmark.",
        "platform": platform.platform(),
        "filesystem": next(run["filesystem"] for run in runs if "filesystem" in run),
        "ncduVersion": subprocess.check_output([str(binaries["ncdu"]), "--version"], text=True).strip() if "ncdu" in binaries else None,
        "binarySHA256": {name: hashlib.sha256(path.read_bytes()).hexdigest() for name, path in binaries.items()},
        "sourceSHA256": {str(path.relative_to(repo)): hashlib.sha256(path.read_bytes()).hexdigest() for path in source_paths},
        "runs": runs,
        "medianSeconds": {name: statistics.median(run["seconds"] for run in runs if run["program"] == name) for name in sorted({run["program"] for run in runs})},
    }
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"medianSeconds": report["medianSeconds"], "report": str(args.output)}), flush=True)


if __name__ == "__main__":
    main()
