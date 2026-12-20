#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Vendored from ops/ci-kit (eb4ac15). Require a nonempty scan and report its size.
"""Lint Forgejo Actions workflow and composite action YAML files for known
Forgejo 17 / forgejo-runner pitfalls (pure Python stdlib, no external deps).

Rules checked:
  1. Step names must not contain `${{ ... }}` expressions (Forgejo stores raw
     YAML step names at task creation and `runnerv1.StepState` has no `Name`
     field, so expressions render verbatim in the Actions UI).
  2. Job-level reusable workflows (`jobs.<id>.uses:`) must use same-instance
     `owner/repo/...` syntax, never `https://...` (Forgejo skips server-side
     expansion for URL reusable workflows and leaves jobs stuck with
     `runs_on: []`).
  3. Step-level local composite actions (`steps[].uses:`) referencing
     `ops/ci-kit/...` (including bare `ops/ci-kit/actions/...` refs) must use
     the full `https://...` Forgejo URL (`forgejo-runner` resolves bare
     `owner/repo` against data.forgejo.org).
  4. `workflow_call` must not declare `secrets:` (Forgejo Actions rejects it;
     callers pass `secrets: inherit`).
  5. Reusable workflows (`on.workflow_call`) must use literal `runs-on:`, not
     `${{ ... }}` expressions.
  6. `CARGO_TARGET_DIR` must not embed run-unique variables (`github.run_id`,
     `github.run_number`, `github.run_attempt`, `github.sha`, `$GITHUB_RUN_ID`,
     `$GITHUB_RUN_NUMBER`, `$GITHUB_RUN_ATTEMPT`, `$GITHUB_SHA`), which break
     incremental Cargo caching and bloat Kata PVCs.

Usage:
  lint-forgejo-workflows.py [FILE_OR_DIR ...]
  (defaults to `.forgejo/workflows` and `actions` if present)
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

STEP_DASH_NAME_EXPR_RE = re.compile(r"^(\s*)-\s+name:\s*.*\$\{\{")
STEP_KEY_NAME_EXPR_RE = re.compile(r"^(\s+)name:\s*.*\$\{\{")
JOB_USES_URL_RE = re.compile(r"^(\s{4})uses:\s*['\"]?https?://")
STEP_USES_BARE_CI_KIT_RE = re.compile(r"^(\s+)(?:-\s+)?uses:\s*['\"]?ops/ci-kit/")
BARE_CI_KIT_ACTIONS_RE = re.compile(r"^\s*(?:-\s+)?uses:\s*['\"]?ops/ci-kit/actions/")
WORKFLOW_CALL_RE = re.compile(r"^\s+workflow_call\s*:")
WORKFLOW_CALL_SECRETS_RE = re.compile(r"^(\s+)secrets\s*:")
RUNS_ON_EXPR_RE = re.compile(r"^\s+runs-on:\s*.*\$\{\{")
CARGO_TARGET_DIR_RUN_UNIQUE_RE = re.compile(
    r"\bCARGO_TARGET_DIR\s*[:=].*(?:"
    r"\$\{\{\s*github\.(?:run_id|run_number|run_attempt|sha)\s*\}\}"
    r"|\$\{?GITHUB_(?:RUN_ID|RUN_NUMBER|RUN_ATTEMPT|SHA)\}?"
    r")"
)
STEPS_HEADER_RE = re.compile(r"^(\s+)steps\s*:\s*(?:#.*)?$")
STEP_ITEM_RE = re.compile(r"^(\s*)-\s+")
BLOCK_SCALAR_RE = re.compile(r":\s*[|>][+-]?\d*\s*(?:#.*)?$")
TOP_KEY_RE = re.compile(r"^([A-Za-z0-9_-]+)\s*:")


def collect_files(args: list[str]) -> list[Path]:
    targets = [Path(a) for a in args] if args else [Path(".forgejo/workflows"), Path("actions")]
    files: list[Path] = []
    for t in targets:
        if t.is_file() and t.suffix in {".yaml", ".yml"}:
            files.append(t)
        elif t.is_dir():
            for p in sorted(t.rglob("*")):
                if p.is_file() and p.suffix in {".yaml", ".yml"}:
                    files.append(p)
    return files


def lint_file(path: Path) -> list[str]:
    errors: list[str] = []
    lines = path.read_text(encoding="utf-8").splitlines()
    top_section = ""
    in_workflow_call = False
    wf_call_indent = 0
    is_reusable_workflow = False
    block_indent: int | None = None
    steps_indent: int | None = None
    step_key_indent: int | None = None

    for lineno, raw in enumerate(lines, start=1):
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw) - len(raw.lstrip(" "))

        # Check CARGO_TARGET_DIR both in YAML env: mappings and inside run: block scalars.
        if CARGO_TARGET_DIR_RUN_UNIQUE_RE.search(raw):
            errors.append(
                f"{path}:{lineno}: `CARGO_TARGET_DIR` must not embed run-unique identifiers "
                f"(use a stable path or `ci-kit build-dir` so Cargo incremental caches survive across runs)"
            )

        if block_indent is not None:
            if indent > block_indent:
                continue
            block_indent = None

        if indent == 0:
            m_top = TOP_KEY_RE.match(raw)
            if m_top:
                top_section = m_top.group(1)
            in_workflow_call = False
            steps_indent = None
            step_key_indent = None

        if steps_indent is not None and indent <= steps_indent:
            steps_indent = None
            step_key_indent = None

        if top_section == "on":
            if WORKFLOW_CALL_RE.match(raw):
                in_workflow_call = True
                is_reusable_workflow = True
                wf_call_indent = indent
            elif in_workflow_call:
                if indent <= wf_call_indent:
                    in_workflow_call = False
                elif WORKFLOW_CALL_SECRETS_RE.match(raw) and indent == wf_call_indent + 2:
                    errors.append(
                        f"{path}:{lineno}: `on.workflow_call.secrets` is unsupported in Forgejo Actions "
                        f"(omit it and pass `secrets: inherit` in callers)"
                    )

        if top_section in {"jobs", "runs"}:
            m_steps = STEPS_HEADER_RE.match(raw)
            if m_steps:
                steps_indent = len(m_steps.group(1))
                step_key_indent = None
            elif steps_indent is not None:
                m_item = STEP_ITEM_RE.match(raw)
                if m_item and len(m_item.group(1)) >= steps_indent and (step_key_indent is None or len(m_item.group(1)) < step_key_indent):
                    step_key_indent = len(m_item.group(1)) + 2
                    if STEP_DASH_NAME_EXPR_RE.match(raw):
                        errors.append(
                            f"{path}:{lineno}: step `name:` contains `${{{{ ... }}}}` which Forgejo renders "
                            f"literally in the Actions UI (put matrix expressions in job `name:` instead)"
                        )
                elif step_key_indent is not None and indent == step_key_indent and STEP_KEY_NAME_EXPR_RE.match(raw):
                    errors.append(
                        f"{path}:{lineno}: step `name:` contains `${{{{ ... }}}}` which Forgejo renders "
                        f"literally in the Actions UI (put matrix expressions in job `name:` instead)"
                    )

            if top_section == "jobs" and JOB_USES_URL_RE.match(raw):
                errors.append(
                    f"{path}:{lineno}: job-level reusable workflow `uses:` must use same-instance "
                    f"`owner/repo/...` syntax instead of a full `https://` URL"
                )
            if (steps_indent is not None and STEP_USES_BARE_CI_KIT_RE.match(raw)) or BARE_CI_KIT_ACTIONS_RE.match(raw):
                errors.append(
                    f"{path}:{lineno}: step-level `ops/ci-kit` composite action `uses:` must use the "
                    f"full Forgejo `https://...` URL (bare `owner/repo` resolves against data.forgejo.org)"
                )
            if is_reusable_workflow and top_section == "jobs" and RUNS_ON_EXPR_RE.match(raw):
                errors.append(
                    f"{path}:{lineno}: reusable workflow `runs-on:` must be a literal label, not an expression"
                )

        if BLOCK_SCALAR_RE.search(raw):
            block_indent = indent

    return errors


def main(argv: list[str]) -> int:
    files = collect_files(argv)
    if not files:
        sys.exit("workflow-lint: no Forgejo workflow files found")
    print(f"workflow-lint: checking {len(files)} Forgejo workflow files")
    all_errors: list[str] = []
    for f in files:
        all_errors.extend(lint_file(f))
    for err in all_errors:
        print(err, file=sys.stderr)
    return 1 if all_errors else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
