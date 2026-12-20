#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Check that retained measurements support the documented SP-002 conclusions."""
from pathlib import Path
import json

EVIDENCE = Path(__file__).resolve().parent / "evidence"
j = json.loads((EVIDENCE / "observations.json").read_text())
checks = []

def check(name, condition):
    assert condition, name
    checks.append(name)

check("ran without root", not j["environment"]["euid_is_root"])
check("APFS fixture", j["environment"]["filesystem"] == "apfs")
m = j["metadata"]
regular, link = m["root-a/regular.bin"], m["root-b/hardlink.bin"]
check("hard links share inode", regular["posix"]["inode"] == link["posix"]["inode"])
check("hard links share opaque resource identifier", regular["foundation"]["resource_id_hash"] == link["foundation"]["resource_id_hash"])
check("resource identifier hash uses bytes", regular["foundation"]["resource_id_encoding"] == "DataBytes")
if j["clone_creation"]["result"] == 0:
    clone = m["root-a/clone.bin"]
    check("clone has distinct inode", clone["posix"]["inode"] != regular["posix"]["inode"])
    check("clone sharing evidence", clone["foundation"]["may_share"] is True)
    check("clone and original initially share content identifier", clone["foundation"]["content_id"] == regular["foundation"]["content_id"])
fork = m["root-a/resource-fork.bin"]
check("resource fork created", j["resource_fork_creation"]["result"] == 0)
check("logical fork size distinction", fork["foundation"]["file_size"] == 3 and fork["foundation"]["total_size"] == 8195)
check("allocated fork distinction", fork["foundation"]["file_allocated"] == 4096 and fork["foundation"]["total_allocated"] == 12288)
check("st_blocks includes resource-fork allocation", fork["posix"]["allocated_512"] == fork["foundation"]["total_allocated"])
bulk_fork = next(row for row in j["bulk_fixture"]["rows"] if row["path"] == "root-a/resource-fork.bin")
check("bulk all-fork logical measure parity", bulk_fork["total_size"] == 8195 and bulk_fork["data_size"] == 3)
check("bulk all-fork allocated measure parity", bulk_fork["total_allocated"] == 12288 and bulk_fork["data_allocated"] == 4096)
check("sparse extent deallocation succeeded", j["sparse_punch"]["result"] == 0)
sparse = m["root-a/sparse.bin"]
check("sparse logical length preserved", sparse["posix"]["data_size"] == 16777216)
check("sparse allocation below logical length", sparse["foundation"]["total_allocated"] < sparse["foundation"]["total_size"])
paths = j["foundation_enumeration"]["paths"]
check("relative paths sanitized", all(not p.startswith("/") and p != "<outside-fixture>" for p in paths))
check("package contents traversed by default", "Example.app/Contents/Info.plist" in paths)
check("package descendants can be skipped", "Example.app/Contents/Info.plist" not in j["foundation_skip_packages"]["paths"])
check("symlink entries retained without recursive traversal", "root-a/self-cycle" in paths and not any("self-cycle/" in p or "link-to-root-b/" in p for p in paths))
check("unreadable descendant is error, not empty success", m["denied/secret"]["posix"]["errno"] == 13 and len(j["foundation_enumeration"]["errors"]) == 1)
check("bulk scanner preserves access failure", j["bulk_fixture"]["errors"] == 1 and j["bulk_fixture_exit"] == 2)
cache = j["url_cache_mutation"]
check("same URL retained stale metadata", cache["same_url_after"]["file_size"] == 3)
check("fresh and cleared URL refresh metadata", cache["fresh_url_after"]["file_size"] == 100 and cache["cleared_url_after"]["file_size"] == 100)
seq = j["identity_sequence"]
check("rename preserves inode", seq["original"]["posix"]["inode"] == seq["renamed"]["posix"]["inode"])
check("cached removed path is not existence proof", seq["old_url_after_rename"]["file_size"] == 4 and seq["old_path_fresh"]["posix"]["errno"] == 2)
check("same-size mutation preserves content identifier", seq["same_size_mutation"]["foundation"]["content_id"] == seq["original"]["foundation"]["content_id"])
before, restored = seq["renamed"]["posix"], seq["mtime_restored"]["posix"]
check("mtime can be restored after mutation", (before["mtime_seconds"], before["mtime_nanoseconds"]) == (restored["mtime_seconds"], restored["mtime_nanoseconds"]))
check("ctime detects that mutation despite restored mtime", (before["ctime_seconds"], before["ctime_nanoseconds"]) != (restored["ctime_seconds"], restored["ctime_nanoseconds"]))
check("atomic replacement changes inode", seq["atomic_replacement"]["posix"]["inode"] != seq["original"]["posix"]["inode"])
totals = j["root_overlap_accounting"]
check("overlap and hard links need separate deduplication", totals["naive_regular_entries"] > totals["unique_path_entries"] > totals["unique_objects"])
for trial in j["benchmarks"]:
    for method in ("foundation", "posix", "bulk"):
        check(f"benchmark {trial['trial']} {method} count parity", trial[method]["entries"] == 20100 and trial[method]["files"] == 20000 and trial[method]["errors"] == 0)
        check(f"benchmark {trial['trial']} {method} byte parity", trial[method]["logical_data_fork"] == 2560000)
volume_path = EVIDENCE / "isolated-volume.json"
if volume_path.exists():
    volume = json.loads(volume_path.read_text())
    if volume["image_creation_exit"] == 0 and volume["attached"]:
        check("isolated image detached", volume["detached"])
        before, after = volume["before_remount"], volume["after_remount"]
        check("remount preserves native file ID and volume UUID", before["posix"]["inode"] == after["posix"]["inode"] and before["foundation"]["volume_uuid_hash"] == after["foundation"]["volume_uuid_hash"])
        check("remount changed observed opaque resource identifier bytes", before["foundation"]["resource_id_hash"] != after["foundation"]["resource_id_hash"] and before["foundation"]["resource_id_encoding"] == after["foundation"]["resource_id_encoding"] == "DataBytes")
print(json.dumps({"passed": len(checks), "checks": checks}, indent=2))
