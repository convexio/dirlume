#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Verify measured boundaries, correctness controls and source/evidence bindings."""
import hashlib
import json
from pathlib import Path
import sys

root=Path(__file__).resolve().parent
evidence=Path(sys.argv[1]) if len(sys.argv)>1 else root/"evidence"
manifest=json.loads((evidence/"manifest.json").read_text())
checks=[]
def check(name,condition):
    assert condition,name
    checks.append(name)
def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()
for name,expected in manifest["source_sha256"].items():check("source "+name,digest(root/name)==expected)
for name,expected in manifest["artifact_sha256"].items():check("artifact "+name,digest(evidence/name)==expected)
environment=json.loads((evidence/"environment.json").read_text())
for run in environment["runs"]:
    count=run["entries"];d=json.loads((evidence/f"index-{count}.json").read_text())
    check(f"{count}: correct aggregates",d["aggregate_correct"] and d["file_count_correct"])
    check(f"{count}: comparable wide totals",d["wide_aggregate_correct"])
    check(f"{count}: tied keyset direction",d["tied_key_control"])
    check(f"{count}: requested scale",d["entries"]==count and d["directories"]==count//100)
    check(f"{count}: overlapping scopes",d["overlapping_roots"]["naive_visits"]>d["overlapping_roots"]["normalized_root_files"])
    check(f"{count}: bounded pages",all(v["rows"]<=200 for v in d["query_timings"].values()))
    check(f"{count}: indexed largest plan",any("largest" in " ".join(row) for row in d["query_plans"]["largest_page"]))
    check(f"{count}: valid delta propagation",d["delta_invalidation"]["correct"])
    concurrent=d["concurrent_ingest"]
    check(f"{count}: successful WAL overlap",concurrent["commits"]==50 and not concurrent["errors"] and concurrent["read_samples"]>0)
    check(f"{count}: generation isolation",concurrent["generation_isolation"])
    check(f"{count}: bounded cancellation",d["cancellation"]["sqlite_code"]==9 and d["cancellation"]["milliseconds"]<1000)
    check(f"{count}: bounded treemap",d["treemap"]["geometry_correct"] and d["treemap"]["visible_nodes"]<=2048 and d["treemap"]["hidden_remainder_bytes"]>0)
    check(f"{count}: disposable database removed",run["database_removed_after_collection"])
    if environment["grdb"]["tested"]:
        g=json.loads((evidence/f"grdb-{count}.json").read_text())
        check(f"{count}: pinned GRDB",g["revision"]==environment["grdb"]["revision"])
        check(f"{count}: bounded GRDB query",g["database_pool_query_rows"]==200 and g["query_count"]==100)
        check(f"{count}: GRDB read snapshot",g["read_snapshot_isolation"])
if environment["views_tested"]:
    view=json.loads((evidence/"views.json").read_text())
    check("both native view prototypes",len(view["framework_metrics"])==6)
    check("offscreen scope honest",all(not v["window_was_visible"] for v in view["framework_metrics"].values()))
for p in evidence.glob("*.json"):
    text=p.read_text()
    check("path redaction "+p.name,"/Users/" not in text and "/Volumes/" not in text)
report={"checks":len(checks),"passed":len(checks),"names":checks}
print(json.dumps(report,indent=2))
