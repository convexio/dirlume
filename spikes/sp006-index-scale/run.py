#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Run bounded native index and offscreen-view experiments on generated data."""
import argparse
import datetime as dt
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import time

ROOT=Path(__file__).resolve().parent
WORK=ROOT/".work"
REVISION="b83108d10f42680d78f23fe4d4d80fc88dab3212"
PACKAGE='''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "GRDBBench", platforms: [.macOS("27.0")], dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", revision: "b83108d10f42680d78f23fe4d4d80fc88dab3212")], targets: [.executableTarget(name: "GRDBBench", dependencies: [.product(name: "GRDB", package: "GRDB.swift")])])
'''

def invoke(args,timeout=1200):
    start=time.monotonic()
    r=subprocess.run([str(a) for a in args],capture_output=True,text=True,timeout=timeout)
    if r.returncode:
        message=(r.stdout+r.stderr).replace(str(ROOT),"<SPIKE>").replace(str(Path.home()),"<HOME>")
        raise RuntimeError(f"Experiment command failed ({r.returncode}): "+message)
    return r.stdout.strip(),time.monotonic()-start

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--entries",default="1000000,5000000")
    p.add_argument("--output",type=Path,default=ROOT/"evidence")
    p.add_argument("--skip-grdb",action="store_true")
    p.add_argument("--skip-views",action="store_true")
    p.add_argument("--finalize-existing",action="store_true",help="Recover environment/manifest after completed native probes; never invent measurements")
    args=p.parse_args()
    counts=[int(n) for n in args.entries.split(",")]
    assert all(100000<=n<=5000000 for n in counts)
    WORK.mkdir(exist_ok=True);args.output.mkdir(parents=True,exist_ok=True)
    sources={name:digest(ROOT/name) for name in ["IndexProbe.swift","GRDBProbe.swift","ViewProbe.swift","run.py","verify.py"]}
    runs=[];compile_seconds=None;build_seconds=None
    grdb=WORK/"grdb-package/.build/release/GRDBBench" if not args.skip_grdb else None
    if args.finalize_existing:
        assert not list(WORK.glob("index-run-*")),"Generated database work remains; inspect before recording cleanup"
        for count in counts:
            observed=json.loads((args.output/f"index-{count}.json").read_text())
            assert observed["entries"]==count
            if grdb:json.loads((args.output/f"grdb-{count}.json").read_text())
            runs.append({"entries":count,"native_elapsed_seconds":observed["elapsed_ms"]/1000,"database_removed_after_collection":True})
        if not args.skip_views:json.loads((args.output/"views.json").read_text())
    else:
        compile_command=["xcrun","swiftc","-O","-swift-version","6","-target","arm64-apple-macos27.0",ROOT/"IndexProbe.swift","-o",WORK/"index-probe","-lsqlite3"]
        _,compile_seconds=invoke(compile_command,timeout=180)
        if grdb:
            package=WORK/"grdb-package"
            (package/"Sources/GRDBBench").mkdir(parents=True,exist_ok=True)
            (package/"Package.swift").write_text(PACKAGE)
            shutil.copyfile(ROOT/"GRDBProbe.swift",package/"Sources/GRDBBench/main.swift")
            _,build_seconds=invoke(["swift","build","-c","release","--package-path",package],timeout=600)
        with tempfile.TemporaryDirectory(prefix="index-run-",dir=WORK) as temporary:
            for count in counts:
                db=Path(temporary)/f"index-{count}.sqlite"
                summary,seconds=invoke([WORK/"index-probe","--database",db,"--entries",count,"--output",args.output/f"index-{count}.json"])
                if grdb:
                    invoke([grdb,"--database",db,"--output",args.output/f"grdb-{count}.json"],timeout=120)
                runs.append({"entries":count,"wall_seconds":seconds,"summary":summary,"database_removed_after_collection":True})
        if not args.skip_views:
            invoke(["xcrun","swiftc","-O","-swift-version","6","-target","arm64-apple-macos27.0","-parse-as-library",ROOT/"ViewProbe.swift","-o",WORK/"view-probe"],timeout=180)
            invoke([WORK/"view-probe","--output",args.output/"views.json"],timeout=180)
    # diskutil accepts a device/mount point, not an arbitrary directory.
    device=invoke(["df","-P",WORK])[0].splitlines()[-1].split()[0]
    disk,_=invoke(["diskutil","info","-plist",device])
    disk_info=plistlib.loads(disk.encode())
    environment={
        "collected_at_utc":dt.datetime.now(dt.timezone.utc).isoformat(),
        "macOS":invoke(["sw_vers","-productVersion"])[0],
        "build":invoke(["sw_vers","-buildVersion"])[0],
        "hardware_model":invoke(["sysctl","-n","hw.model"])[0],
        "physical_memory_bytes":int(invoke(["sysctl","-n","hw.memsize"])[0]),
        "architecture":invoke(["uname","-m"])[0],
        "swift":invoke(["xcrun","swiftc","--version"])[0],
        "filesystem":disk_info.get("FilesystemType",disk_info.get("FilesystemName","unknown")),
        "workload":"generated SQLite entries, no disk-file scan/content reads",
        "cache_state":"warm repeated queries; first sample not guaranteed disk-cold",
        "background_load":"uncontrolled shared development machine; other investigation processes may run",
        "native_compile_seconds":compile_seconds,
        "grdb":{"tested":grdb is not None,"version":"7.11.1","revision":REVISION,"build_seconds":build_seconds if grdb else None},
        "views_tested":not args.skip_views,"runs":runs,
        "source_sha256":sources,
        "wrapper_finalization_recovered":args.finalize_existing,
        "recovery_note":"Native probes completed before a diskutil-directory metadata error; only wrapper finalization was corrected. Native Swift sources were unchanged." if args.finalize_existing else None,
        "limits":["each process RSS is not total app RSS","offscreen view probes do not verify input-to-display or VoiceOver","full normalized schema/observation delivery not implemented"]
    }
    for name,expected in sources.items():
        assert digest(ROOT/name)==expected,f"source changed during execution: {name}"
    (args.output/"environment.json").write_text(json.dumps(environment,indent=2,sort_keys=True)+"\n")
    artifacts={p.name:digest(p) for p in sorted(args.output.iterdir()) if p.is_file() and p.name!="manifest.json"}
    (args.output/"manifest.json").write_text(json.dumps({"schema_version":1,"source_sha256":sources,"artifact_sha256":artifacts},indent=2,sort_keys=True)+"\n")
    print(json.dumps({"entries":counts,"grdb":grdb is not None,"offscreen_views":not args.skip_views,"temporary_databases_removed":True}))

if __name__=="__main__":main()
