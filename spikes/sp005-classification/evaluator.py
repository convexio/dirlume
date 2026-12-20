# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Bounded declarative classification experiment; never executes project code."""
from __future__ import annotations

import ast
import configparser
import json
import os
from pathlib import Path, PurePosixPath
import stat
import tomllib
import xml.etree.ElementTree as ET

PROJECT_MARKERS = (
    "package.json", "Cargo.toml", "pyproject.toml", "tox.ini", "noxfile.py",
    "Package.swift", "build.gradle", "build.gradle.kts", "settings.gradle",
    "settings.gradle.kts", "pom.xml", "Example.csproj",
)
HAZARDS = {
    "modified": "locally modified or unpublished content",
    "offline_required": "cache is needed for offline regeneration",
    "protected": "user-protected scope",
    "active_owner": "owning process is active",
    "source_mixed": "user or application state is mixed into the candidate",
    "unknown_ownership": "shared/ambiguous owner",
}
STATE_NAMES = {"LocalHistory", "Cookies", "History", "Login Data", "Bookmarks",
               "credentials.toml", "settings.xml", "user-document.txt",
               "local-artifact.pom", "editable.egg-link"}


class Unresolved(ValueError):
    pass


def local(root: Path, relative: str) -> Path:
    value = PurePosixPath(relative)
    if value.is_absolute() or ".." in value.parts:
        raise Unresolved("scope escape")
    current = root
    for component in value.parts:
        current = current / component
        try:
            mode = current.lstat().st_mode
        except OSError as error:
            raise Unresolved("inaccessible/missing path") from error
        if stat.S_ISLNK(mode):
            raise Unresolved("symlink path component")
    return current


def bounded_text(path: Path, limit: int) -> str:
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        info = os.fstat(descriptor)
        if not stat.S_ISREG(info.st_mode) or info.st_size > limit:
            raise Unresolved("manifest type/size bound")
        data = os.read(descriptor, limit + 1)
        if len(data) > limit:
            raise Unresolved("manifest size bound")
        return data.decode("utf-8")
    except (OSError, UnicodeError) as error:
        raise Unresolved("manifest read/encoding") from error
    finally:
        os.close(descriptor)


def valid_marker(path: Path, limit: int) -> bool:
    text = bounded_text(path, limit)
    name = path.name
    try:
        if name == "package.json":
            value = json.loads(text)
            return isinstance(value, dict) and (
                isinstance(value.get("name"), str)
                or isinstance(value.get("dependencies"), dict)
                or isinstance(value.get("devDependencies"), dict))
        if name in {"Cargo.toml", "pyproject.toml"}:
            value = tomllib.loads(text)
            keys = {"package", "workspace"} if name == "Cargo.toml" else {"project", "tool"}
            return bool(keys.intersection(value)) and all(
                isinstance(value[key], dict) for key in keys.intersection(value))
        if name in {"pom.xml", "Example.csproj"}:
            if "<!DOCTYPE" in text.upper() or "<!ENTITY" in text.upper():
                return False
            value = ET.fromstring(text)
            expected = "project" if name == "pom.xml" else "Project"
            return value.tag.rsplit("}", 1)[-1] == expected
        if name == "tox.ini":
            value = configparser.ConfigParser(interpolation=None)
            value.read_string(text)
            return any(section == "tox" or section.startswith("testenv")
                       for section in value.sections())
        if name == "noxfile.py":
            tree = ast.parse(text)
            return any(isinstance(node, (ast.Import, ast.ImportFrom))
                       and ("nox" in [item.name for item in node.names]
                            if isinstance(node, ast.Import) else node.module == "nox")
                       for node in ast.walk(tree))
        if name == "Package.swift":
            return "import PackageDescription" in text and "Package(" in text
        if name.startswith("settings.gradle"):
            return "rootProject" in text or "include(" in text or "include " in text
        if name.startswith("build.gradle"):
            return "plugins" in text or "apply plugin" in text
    except (ValueError, SyntaxError, ET.ParseError, configparser.Error, RecursionError):
        return False
    return False


def nearest_context(root: Path, candidate: Path, limit: int) -> Path | None:
    parent = candidate.parent
    for _ in range(16):
        if not parent.is_relative_to(root):
            break
        # A malformed or unrelated nested project remains a boundary.
        if any(os.path.lexists(parent / marker) for marker in PROJECT_MARKERS):
            return parent
        if parent == root:
            break
        parent = parent.parent
    return None


def inspect_tree(candidate: Path) -> list[str]:
    hazards = []
    count = 0
    pending = [candidate]
    while pending:
        parent = pending.pop()
        for entry in sorted(parent.iterdir()):
            count += 1
            if count > 256:
                return hazards + ["tree inspection bound reached"]
            mode = entry.lstat().st_mode
            if stat.S_ISLNK(mode):
                hazards.append("unresolved descendant symlink")
            elif stat.S_ISDIR(mode):
                pending.append(entry)
            elif entry.name in STATE_NAMES or entry.suffix == ".egg-link":
                hazards.append("stateful/local content marker: " + entry.name)
    return hazards


def classify(root: Path, rule: dict, candidate_relative: str, facts: dict) -> dict:
    result = {
        "rule_id": rule["id"], "rule_version": rule["version"],
        "pack_version": "sp005.1", "recognized": False, "confidence": "low",
        "cleanup_eligibility": "review_only", "allowed_recommendations": ["review"],
        "reasons": [], "evidence": [], "layout_support": "synthetic-v1-only",
        "regeneration_evidence": "unknown", "action_risk": "unresolved",
    }
    try:
        candidate = local(root, candidate_relative)
        if not candidate.is_dir():
            raise Unresolved("candidate is not a directory")
        scope = rule["scope"]
        if scope == "project":
            context = nearest_context(root, candidate, rule["max_manifest_bytes"])
            if context is None:
                raise Unresolved("no project context")
            applicable = []
            for marker in rule["context_markers"]:
                path = context / marker
                if os.path.lexists(path):
                    local(root, str(path.relative_to(root)))
                    if valid_marker(path, rule["max_manifest_bytes"]):
                        applicable.append(marker)
            if not applicable:
                raise Unresolved("nearest project has no valid owner marker")
            override = facts.get("custom_candidate")
            if override is not None:
                if override != candidate_relative or facts.get("bound_owner_root") != str(context.relative_to(root)):
                    raise Unresolved("custom path lacks owner binding")
                result["evidence"].append("explicit custom candidate binding")
            elif candidate.relative_to(context).as_posix() != rule["selector"]:
                raise Unresolved("candidate does not belong to nearest project selector")
            if rule["id"] in {"js.next", "js.vite", "js.turbo"}:
                manifest = json.loads(bounded_text(context / "package.json", 65536))
                dependencies = dict(manifest.get("dependencies", {}))
                dependencies.update(manifest.get("devDependencies", {}))
                dependency = {"js.next": "next", "js.vite": "vite", "js.turbo": "turbo"}[rule["id"]]
                if dependency not in dependencies:
                    raise Unresolved("framework/tool dependency evidence missing")
            result["evidence"].append("nearest owner markers: " + ", ".join(applicable))
        else:
            binding = facts.get("binding", {})
            if (binding.get("candidate") != candidate_relative
                    or binding.get("family") != rule["family"]
                    or not binding.get("provenance")):
                raise Unresolved("global/application location is unbound")
            if scope == "bound_application" and not binding.get("bundle_identity"):
                raise Unresolved("application identity unavailable")
            result["evidence"].append("explicit location/owner binding: " + binding["provenance"])
        structural = []
        for relative in rule["structure_any"]:
            path = candidate / relative
            if os.path.lexists(path):
                local(root, str(path.relative_to(root)))
                structural.append(relative)
        if not structural:
            raise Unresolved("recognized structure missing")
        if rule["id"] in {"python.venv", "python.venv-named"}:
            config = bounded_text(candidate / "pyvenv.cfg", 65536)
            if not any(line.startswith("home =") or line.startswith("home=")
                       for line in config.splitlines()):
                raise Unresolved("pyvenv.cfg lacks home field")
        result["evidence"].append("structure: " + ", ".join(structural))
        result["recognized"] = True
        result["confidence"] = "high"
        result["category"] = rule["category"]
        result["regeneration"] = rule["regeneration"]
        hazards = inspect_tree(candidate)
        hazards += [reason for key, reason in HAZARDS.items() if facts.get(key)]
        if facts.get("version_status") != "fixture-attested":
            hazards.append("tool/application version or layout unresolved")
        if facts.get("regeneration_inputs") != "fixture-attested":
            hazards.append("regeneration inputs not established")
        else:
            result["regeneration_evidence"] = "fixture-attested"
        if facts.get("modification_status") != "fixture-attested-unmodified":
            hazards.append("local modification state unresolved")
        if rule["regeneration"] == "network_and_lock":
            if facts.get("network_available") is not True:
                hazards.append("network regeneration not available")
            if facts.get("lock_or_source_receipt") is not True:
                hazards.append("dependency regeneration receipt absent")
        if rule["always_review"]:
            hazards.append("rule requires manual review for retained/offline/state risks")
        if hazards:
            result["reasons"].extend(sorted(set(hazards)))
            # Owner/type confidence and operational risk are separate.
            if facts.get("unknown_ownership") or facts.get("version_status") != "fixture-attested":
                result["confidence"] = "medium"
            result["action_risk"] = "manual_review"
        else:
            result["cleanup_eligibility"] = "candidate_after_preview"
            result["allowed_recommendations"] = ["cleanup", "exclude", "review"]
            result["action_risk"] = "reviewed_preview_required"
        return result
    except (Unresolved, OSError, ValueError, RecursionError) as error:
        result["reasons"].append(str(error))
        return result
