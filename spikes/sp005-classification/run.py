#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Generate disposable, bounded rule fixtures; retain observations, never user data."""
from __future__ import annotations

import argparse
import copy
import datetime as dt
import hashlib
import json
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

from evaluator import classify

ROOT = Path(__file__).resolve().parent
MARKERS = {
    "package.json": json.dumps({"name": "fixture", "devDependencies": {
        "next": "fixture", "vite": "fixture", "turbo": "fixture"}}),
    "turbo.json": '{"tasks":{"build":{"outputs":[]}}}',
    "Cargo.toml": '[package]\nname = "fixture"\nversion = "0.0.0"\n',
    "pyproject.toml": '[project]\nname = "fixture"\nversion = "0.0.0"\n',
    "tox.ini": "[tox]\nenvlist=py\n[testenv]\ncommands=python --version\n",
    "noxfile.py": "import nox\n",
    "Package.swift": '// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: "Fixture")\n',
    "build.gradle": "plugins { id 'java' }\n",
    "build.gradle.kts": 'plugins { java }\n',
    "settings.gradle": "rootProject.name = 'fixture'\n",
    "settings.gradle.kts": 'rootProject.name = "fixture"\n',
    "pom.xml": "<project><modelVersion>4.0.0</modelVersion></project>",
    "Example.csproj": '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>',
}


def write(path: Path, data: str = "synthetic-cache-data") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(data)


def setup(root: Path, rule: dict, base="project") -> tuple[str, dict]:
    context = root / base
    context.mkdir(parents=True)
    if rule["scope"] == "project":
        for marker in rule["context_markers"]:
            write(context / marker, MARKERS.get(marker, "{}"))
    candidate = context / rule["selector"]
    candidate.mkdir(parents=True, exist_ok=True)
    for entry in rule["structure_any"]:
        write(candidate / entry,
              "home = /synthetic/python\nversion = 3.15.2\n" if entry.endswith("pyvenv.cfg")
              else "Signature: 8a477f597d28d172789f06886806bc55\n" if entry == "CACHEDIR.TAG"
              else "synthetic-cache-data")
    relative = candidate.relative_to(root).as_posix()
    facts = {
        "version_status": "fixture-attested",
        "regeneration_inputs": "fixture-attested",
        "modification_status": "fixture-attested-unmodified",
        "network_available": True, "lock_or_source_receipt": True,
    }
    if rule["scope"] != "project":
        facts["binding"] = {
            "candidate": relative, "family": rule["family"],
            "provenance": "synthetic explicit operator binding",
            "bundle_identity": "fixture.owner." + rule["family"],
        }
    return relative, facts


def validate_pack(pack: dict) -> None:
    required = {"id", "version", "family", "selector", "context_markers", "structure_any",
                "category", "regeneration", "reference_ids", "scope", "always_review",
                "fixture_layout_version", "max_manifest_bytes"}
    if set(pack) != {"schema_version", "pack_version", "rules"} or pack["schema_version"] != 1:
        raise ValueError("unknown pack schema")
    seen = set()
    for rule in pack["rules"]:
        if set(rule) != required or rule["id"] in seen:
            raise ValueError("unknown predicate/field or duplicate rule")
        seen.add(rule["id"])
        if rule["scope"] not in {"project", "bound_global", "bound_application"}:
            raise ValueError("unknown scope")
        if type(rule["version"]) is not int or rule["version"] < 1:
            raise ValueError("invalid rule version")
        if type(rule["max_manifest_bytes"]) is not int or not 1 <= rule["max_manifest_bytes"] <= 65536:
            raise ValueError("invalid inspection bound")
        for value in [rule["selector"]] + rule["context_markers"] + rule["structure_any"]:
            if not isinstance(value, str) or not value or value.startswith("/") or ".." in Path(value).parts:
                raise ValueError("non-local selector")
        if not rule["structure_any"]:
            raise ValueError("no structural evidence")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "evidence")
    args = parser.parse_args()
    pack = json.loads((ROOT / "rules.json").read_text())
    validate_pack(pack)
    rules = pack["rules"]
    by_id = {rule["id"]: rule for rule in rules}
    work = ROOT / ".work"
    work.mkdir(exist_ok=True)
    checks, cases = [], []

    def check(name: str, condition: bool) -> None:
        checks.append({"name": name, "passed": bool(condition)})

    with tempfile.TemporaryDirectory(prefix="fixtures-", dir=work) as temporary:
        fixture_root = Path(temporary).resolve()

        def record(case_id, rule, relative, facts, expected_recognized, expected_eligibility=None,
                   case_type="synthetic"):
            result = classify(fixture_root, rule, relative, facts)
            expected = {"recognized": expected_recognized}
            if expected_eligibility:
                expected["cleanup_eligibility"] = expected_eligibility
            passed = all(result.get(key) == value for key, value in expected.items())
            cases.append({"id": case_id, "type": case_type, "rule_id": rule["id"],
                          "candidate": relative, "expected": expected, "actual": result, "passed": passed})
            check(case_id, passed)
            return result

        for index, rule in enumerate(rules):
            relative, facts = setup(fixture_root, rule, f"positive-{index}")
            record("recognition/" + rule["id"], rule, relative, facts, True)
            # The structural marker and basename without owner evidence is not recognition.
            relative, facts = setup(fixture_root, rule, f"misleading-{index}")
            context = fixture_root / f"misleading-{index}"
            if rule["scope"] == "project":
                for marker in rule["context_markers"]:
                    (context / marker).unlink(missing_ok=True)
            else:
                facts.pop("binding")
            record("missing-owner/" + rule["id"], rule, relative, facts, False)
            relative, facts = setup(fixture_root, rule, f"no-structure-{index}")
            for entry in rule["structure_any"]:
                (fixture_root / relative / entry).unlink()
            record("missing-structure/" + rule["id"], rule, relative, facts, False)

        # Independent semantic counterexamples for project boundary, parsing and safety.
        for index, name in enumerate(["js.next", "rust.target", "python.ruff", "swift.build",
                                      "gradle.build", "maven.target", "dotnet.obj"]):
            rule = by_id[name]
            relative, facts = setup(fixture_root, rule, f"broken-{index}")
            context = fixture_root / f"broken-{index}"
            for marker in rule["context_markers"]:
                write(context / marker, "not a valid manifest <<")
            record("broken-manifest/" + name, rule, relative, facts, False)

        js = by_id["js.next"]
        relative, facts = setup(fixture_root, js, "outer")
        nested = fixture_root / "outer/child"
        write(nested / "pyproject.toml", MARKERS["pyproject.toml"])
        write(nested / ".next/cache/webpack/cache.pack")
        record("nested-unrelated-boundary", js, "outer/child/.next/cache", facts, False)
        write(nested / "package.json", '{"name":"plain-child"}')
        record("nested-js-does-not-inherit-parent-framework", js, "outer/child/.next/cache", facts, False)

        for marker in ["package.json", "Cargo.toml", "pyproject.toml", "Package.swift"]:
            rule = by_id[{"package.json":"js.next", "Cargo.toml":"rust.target",
                          "pyproject.toml":"python.ruff", "Package.swift":"swift.build"}[marker]]
            relative, facts = setup(fixture_root, rule, "oversize-" + marker.replace(".", "-"))
            write((fixture_root / relative).parents[len(Path(rule["selector"]).parts)-1] / marker, " " * 65537)
            record("bounded-manifest/" + marker, rule, relative, facts, False)

        for field in ["modified", "offline_required", "protected", "active_owner",
                      "source_mixed", "unknown_ownership"]:
            relative, facts = setup(fixture_root, js, "hazard-" + field)
            facts[field] = True
            result = record("action-risk/" + field, js, relative, facts, True, "review_only")
            if field != "unknown_ownership":
                check("confidence-is-not-risk/" + field, result["confidence"] == "high")

        for field in ["version_status", "regeneration_inputs", "modification_status", "network_available", "lock_or_source_receipt"]:
            rule = by_id["npm.download"] if field in {"network_available","lock_or_source_receipt"} else js
            relative, facts = setup(fixture_root, rule, "unresolved-" + field)
            facts.pop(field)
            record("missing-evidence/" + field, rule, relative, facts, True, "review_only")

        relative, facts = setup(fixture_root, js, "custom")
        original = fixture_root / relative
        relocated = fixture_root / "custom/output/cache"
        relocated.parent.mkdir(parents=True)
        original.rename(relocated)
        record("custom-location-unbound", js, "custom/output/cache", facts, False)
        facts.update(custom_candidate="custom/output/cache", bound_owner_root="custom")
        record("custom-location-bound", js, "custom/output/cache", facts, True, "candidate_after_preview")

        relative, facts = setup(fixture_root, js, "symbolic")
        original = fixture_root / relative
        moved = fixture_root / "symbolic/real-cache"
        original.rename(moved)
        original.symlink_to(moved, target_is_directory=True)
        record("candidate-symlink", js, relative, facts, False)
        relative, facts = setup(fixture_root, js, "descendant-link")
        (fixture_root / relative / "linked").symlink_to(fixture_root / "outer")
        record("descendant-symlink", js, relative, facts, True, "review_only")

        for rule_id, state_name in [
                ("app.idea.caches","LocalHistory"), ("app.chrome.cache","Cookies"),
                ("js.dependencies","editable.egg-link"), ("maven.repository","local-artifact.pom"),
                ("cargo.registry","credentials.toml"), ("python.venv","user-document.txt")]:
            rule = by_id[rule_id]
            relative, facts = setup(fixture_root, rule, "state-" + rule_id.replace(".","-"))
            write(fixture_root / relative / state_name)
            record("retained-state/" + state_name, rule, relative, facts, True, "review_only")

        for rule_id in ["app.chrome.cache", "app.chromium.cache", "app.idea.caches", "app.xcode.index"]:
            rule = by_id[rule_id]
            relative, facts = setup(fixture_root, rule, "app-owner-" + rule_id.replace(".","-"))
            facts["binding"].pop("bundle_identity")
            record("missing-app-identity/" + rule_id, rule, relative, facts, False)

        relative, facts = setup(fixture_root, by_id["python.nox"], "inert-nox")
        sentinel = fixture_root / "must-not-exist"
        write(fixture_root / "inert-nox/noxfile.py",
              "import nox\nfrom pathlib import Path\nPath(" + repr(str(sentinel)) + ").write_text('executed')\n")
        record("nox-config-read-without-execution", by_id["python.nox"], relative, facts, True, "review_only")
        check("nox-sentinel-absent", not sentinel.exists())

        relative, facts = setup(fixture_root, js, "bounded-tree")
        for index in range(260):
            write(fixture_root / relative / f"entry-{index}")
        record("tree-bound-requires-review", js, relative, facts, True, "review_only")
        record("path-escape-rejected", js, "../outside", facts, False)

        # Real stdlib-created environment validates an independently generated marker.
        real_root = fixture_root / "real-python"
        write(real_root / "pyproject.toml", MARKERS["pyproject.toml"])
        subprocess.run([sys.executable, "-m", "venv", "--without-pip", str(real_root / ".venv")],
                       check=True, capture_output=True, timeout=60)
        record("real-stdlib-venv", by_id["python.venv"], "real-python/.venv",
               {"version_status":"fixture-attested", "regeneration_inputs":"fixture-attested",
                "network_available":False, "lock_or_source_receipt":False},
               True, "review_only", "stdlib-generated")

        for field, value in [("shell","touch impossible"),("selector","../escape"),("max_manifest_bytes",65537)]:
            poisoned = copy.deepcopy(pack)
            poisoned["rules"][0][field] = value
            try:
                validate_pack(poisoned)
                rejected = False
            except ValueError:
                rejected = True
            check("rule-pack-rejects/" + field, rejected)

    false_positive = sum(not c["expected"]["recognized"] and c["actual"]["recognized"] for c in cases)
    missed = sum(c["expected"]["recognized"] and not c["actual"]["recognized"] for c in cases)
    unsafe = sum(c["expected"].get("cleanup_eligibility") == "review_only"
                 and c["actual"]["cleanup_eligibility"] != "review_only" for c in cases)
    report = {
        "schema_version": 1, "collected_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "environment": {"python": platform.python_version(), "system": platform.system(),
                        "machine": platform.machine(), "data_scope":"newly generated synthetic roots only"},
        "pack_version": pack["pack_version"], "rules": len(rules),
        "families": sorted({rule["family"] for rule in rules}),
        "cases": cases, "checks": checks,
        "summary": {"checks":len(checks), "passed":sum(c["passed"] for c in checks),
                    "classification_cases":len(cases), "recognition_false_positives":false_positive,
                    "missed_candidates":missed, "unsafe_action_false_positives":unsafe,
                    "missing_owner_basename_counterexamples":sum(c["id"].startswith("missing-owner/") for c in cases)},
        "executed_sources_sha256": {
            name: hashlib.sha256((ROOT/name).read_bytes()).hexdigest()
            for name in ["run.py","evaluator.py","rules.json","sources.json",
                         "rules.schema.json","application-inventory.json"]},
        "limitations": [
            "Synthetic layouts are not real application/tool version conformance.",
            "Modification/regeneration/version bindings are explicit fixture facts, not automatically proven from filenames.",
            "Only a stdlib venv has independently generated contents; no personal cache or installed app was inspected.",
            "A Python predicate prototype does not establish native Swift performance or full production classification.",
            "Application cache root derivation and real-version layout verification remain necessary.",
        ],
    }
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output/"observations.json").write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps(report["summary"],indent=2))
    raise SystemExit(any(not c["passed"] for c in checks))


if __name__ == "__main__":
    main()
