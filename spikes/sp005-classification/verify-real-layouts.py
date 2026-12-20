#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Verify actual pinned-tool observations, including honest predicate misses."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parent
report = json.loads((ROOT/"evidence/real-layouts.json").read_text())
assert report["fixtures_removed"]
rows = {row["label"]:row for row in report["observations"]}
assert len(rows) == 13
matched = {"cargo-target","swiftpm-build","go-build-cache","npm-dependencies",
           "python-venv","ruff-cache","gradle-project-cache"}
mismatched = {"python-bytecode","gradle-build","npm-download-cache",
              "pnpm-dependencies","pnpm-store"}
for label in matched:
    assert rows[label]["exists"] and rows[label]["actual"]["recognized"], label
for label in mismatched:
    assert rows[label]["exists"] and not rows[label]["actual"]["recognized"], label
assert not rows["maven-target"]["exists"]
assert all(row["actual"]["cleanup_eligibility"] == "review_only" for row in rows.values())
assert report["assertions"] == [{"name":"npm-postinstall-not-executed","passed":True},
                                {"name":"pnpm-postinstall-not-executed","passed":True}]
failures = [row["label"] for row in report["commands"] if row.get("exit_code") != 0]
assert failures == ["yarn-version","maven-offline-compile"], failures
assert report["summary"]["recognized_by_synthetic_predicate"] == 7
for name,digest in report["executed_sources_sha256"].items():
    assert hashlib.sha256((ROOT/name).read_bytes()).hexdigest() == digest, name
serialized=(ROOT/"evidence/real-layouts.json").read_text()
assert "/Users/" not in serialized and "/Volumes/" not in serialized
print("Verified 13 real-layout observations: 7 recognized, 5 explicit predicate misses, 1 unavailable Maven artifact; npm/pnpm scripts blocked, fixtures removed, source hashes and path redaction passed")
