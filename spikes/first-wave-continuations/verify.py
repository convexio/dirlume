#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Check filesystem observations from disposable macOS disk images."""
import argparse
import hashlib
import json
from pathlib import Path

# The recorded errno values come from Darwin even when replayed on another OS.
DARWIN_EEXIST = 17
DARWIN_ENOTSUP = 45

ROOT = Path(__file__).resolve().parent
EVIDENCE = ROOT / "evidence"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--record-manifest", action="store_true")
args = parser.parse_args()
j = json.loads((EVIDENCE / "observations.json").read_text())
checks = []


def check(name, condition):
    assert condition, name
    checks.append(name)


check("all owned images detached", j["ownedImagesDetached"])
rows = {item["personality"]: item for item in j["filesystems"]}
check("three named format attempts recorded", set(rows) == {"Case-sensitive APFS", "Journaled HFS+", "ExFAT"})
for personality in ["Case-sensitive APFS", "Journaled HFS+"]:
    row = rows[personality]
    check(personality + ": image creation, attachment and detachment succeeded",
          row["imageCreateExit"] == row["attachExit"] == row["detachExit"] == 0)
    data = row["observations"]
    check(personality + ": no root", data["euidIsRoot"] is False)
    check(personality + ": raw/native and Foundation names agree", data["foundationPosixNamesAgree"])
    case, norm = data["case"], data["unicode"]
    check(personality + ": initial case and Unicode files created", case["first"]["created"] and norm["first"]["created"])
    check(personality + ": equivalent Unicode creation refused", norm["second"]["created"] is False
          and norm["second"]["errno"] == DARWIN_EEXIST)
    check(personality + ": equivalent Unicode lookup names one object", norm["first"]["inode"] == norm["second"]["inode"])
    check(personality + ": name encodings distinguished from String equality", norm["utf8BytesDiffer"] and norm["swiftStringsCompareEqual"])
    check(personality + ": resource fork available", data["resourceFork"]["setResult"] == 0 and data["resourceFork"]["readLength"] == 8192)
    check(personality + ": owned xattr available", data["customXattr"]["setResult"] == 0 and data["customXattr"]["readLength"] == 14)
    check(personality + ": hardlinks and symlinks supported", data["hardLink"]["result"] == data["symlink"]["result"] == 0)
    fork = data["forkMetadata"]
    check(personality + ": data vs total fork lengths", fork["dataLength"] == fork["fileSize"] == 3 and fork["totalFileSize"] == 8195)
    check(personality + ": data vs total fork allocations", fork["fileAllocatedSize"] == 4096
          and fork["totalFileAllocatedSize"] == fork["reportedBlockAllocation"] == 12288)
    check(personality + ": no AppleDouble sidecars in measured native-fork formats", data["appleDoubleSidecars"] == [])
    sparse = data["sparseMetadata"]
    check(personality + ": sparse-style logical fixture correct", sparse["dataLength"] == sparse["totalFileSize"] == 16 * 1024 * 1024)
apfs, hfs = rows["Case-sensitive APFS"]["observations"], rows["Journaled HFS+"]["observations"]
check("APFSX reports case sensitivity", apfs["capabilities"]["caseSensitiveNames"] is True)
check("APFSX creates distinct case objects", apfs["case"]["second"]["created"]
      and apfs["case"]["first"]["inode"] != apfs["case"]["second"]["inode"])
check("APFSX retains first composed Unicode representation", "c3a92e747874" in apfs["posixEntriesUTF8Hex"]
      and "65cc812e747874" not in apfs["posixEntriesUTF8Hex"])
check("APFSX clone syscall succeeded", apfs["clone"]["result"] == 0)
check("APFSX sparse capability and observed allocation agree", apfs["capabilities"]["sparseFiles"] is True
      and apfs["sparseMetadata"]["isSparse"] is True
      and apfs["sparseMetadata"]["totalFileAllocatedSize"] < apfs["sparseMetadata"]["totalFileSize"])
check("HFS reports case insensitivity", hfs["capabilities"]["caseSensitiveNames"] is False)
check("HFS rejects alternate case", hfs["case"]["second"]["created"] is False
      and hfs["case"]["second"]["errno"] == DARWIN_EEXIST
      and hfs["case"]["first"]["inode"] == hfs["case"]["second"]["inode"])
check("HFS raw directory representation is decomposed", "65cc812e747874" in hfs["posixEntriesUTF8Hex"]
      and "c3a92e747874" not in hfs["posixEntriesUTF8Hex"])
check("HFS clone syscall unsupported in fixture", hfs["clone"]["result"] == -1
      and hfs["clone"]["errno"] == DARWIN_ENOTSUP)
check("HFS sparse-style file fully allocated", hfs["capabilities"]["sparseFiles"] is False
      and hfs["sparseMetadata"]["totalFileAllocatedSize"] == hfs["sparseMetadata"]["totalFileSize"])
check("HFS absent isSparse remains null, not false", hfs["sparseMetadata"]["isSparse"] is None)
exfat = rows["ExFAT"]
check("ExFAT attempt is explicitly unmeasured", exfat["imageCreateExit"] != 0 and "observations" not in exfat)
check("both bounded ExFAT image recipes recorded", len(exfat["imageCreationAttempts"]) == 2
      and all(item["exit"] != 0 for item in exfat["imageCreationAttempts"]))
mount = rows["Case-sensitive APFS"]
check("actual mounted device boundary observed", mount["differentDevices"])
check("different filesystem is not independent backing storage", mount["imageBackingStoreOnSourceDevice"])
for name, expected_hash in j["sourcesSHA256"].items():
    check("executed source binding: " + name, hashlib.sha256((ROOT / name).read_bytes()).hexdigest() == expected_hash)
serialized = (EVIDENCE / "observations.json").read_text()
check("retained evidence path redaction", "/Users/" not in serialized and "/Volumes/" not in serialized)
summary = {"passed": len(checks), "checks": checks}
(EVIDENCE / "verification.json").write_text(json.dumps(summary, indent=2) + "\n")
paths = [ROOT / name for name in ["Metadata.swift", "run.py", "verify.py"]] + [
    EVIDENCE / name for name in ["observations.json", "verification.json"]]
manifest = {"schemaVersion": 1, "sha256": {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}}
manifest_path = EVIDENCE / "run-manifest.json"
if args.record_manifest:
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
else:
    assert json.loads(manifest_path.read_text()) == manifest, "Source/artifact binding changed"
print(json.dumps({"checks": len(checks), "passed": len(checks), "manifest": "recorded" if args.record_manifest else "verified"}))
