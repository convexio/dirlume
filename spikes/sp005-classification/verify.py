#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Verify retained synthetic observations and their exact source/data bindings."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parent
report = json.loads((ROOT / "evidence/observations.json").read_text())
pack = json.loads((ROOT / "rules.json").read_text())
assert report["rules"] == len(pack["rules"]) == 37
assert report["summary"]["checks"] == report["summary"]["passed"] == 162
assert report["summary"]["classification_cases"] == 153
assert report["summary"]["recognition_false_positives"] == 0
assert report["summary"]["missed_candidates"] == 0
assert report["summary"]["unsafe_action_false_positives"] == 0
assert all(case["passed"] for case in report["cases"])
assert all(check["passed"] for check in report["checks"])
required = {"javascript","rust","python","swift","xcode","go","gradle","maven","dotnet"}
assert required.issubset(report["families"])
recognized = {case["rule_id"] for case in report["cases"]
              if case["id"].startswith("recognition/") and case["actual"]["recognized"]}
assert recognized == {rule["id"] for rule in pack["rules"]}
for case in report["cases"]:
    assert not case["candidate"].startswith("/")
    if case["actual"]["cleanup_eligibility"] == "candidate_after_preview":
        assert case["actual"]["regeneration_evidence"] == "fixture-attested"
        assert case["actual"]["action_risk"] == "reviewed_preview_required"
for name, digest in report["executed_sources_sha256"].items():
    assert hashlib.sha256((ROOT/name).read_bytes()).hexdigest() == digest, name
serialized = (ROOT/"evidence/observations.json").read_text()
assert "/Users/" not in serialized and "/Volumes/" not in serialized
assert not any(ROOT.glob(".work/fixtures-*")), "Disposable fixture still present"
print("Verified 162 checks, 153 synthetic/stdlib cases, 37 rules, required families, source/data hashes and path redaction")
