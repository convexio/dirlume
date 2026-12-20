#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check repository metadata and prose with the ops/ci-kit doc rules (eb4ac15)."""

import os
import re
import subprocess
import sys
from pathlib import Path

RULES = {
    "non-canonical brand spelling": re.compile(r"\b(Dir[L]ume|Lit[R]isk|Lit [R]isk|Quota[T]race)\b"),
    "local workstation path": re.compile(r'(?<![\w$":/])(/home/|/var/home/|/Users/|[A-Z]:\\{1,2})\w'),
    "wiki link": re.compile(r"atlassian\.net|/wiki/spaces/|pageId=|/display/[A-Z]", re.I),
}
PHONE = re.compile(r"(?<![\w.])(\+|00)[1-9][\d ()/-]{6,}\d")
FICTIONAL_PHONE = re.compile(r"^\+1[ ()-]*555[ ()-]*01")
EMAIL = re.compile(r"[\w.%+-]+@((?:[\w-]+\.)+[a-z]{2,})\b", re.I)
EXAMPLE_HOST = re.compile(
    r"(^|\.)(example|invalid|test|localhost)$|(^|\.)example\.(com|org|net)$"
    r"|^127\.\d+\.\d+\.\d+$|^\[::1\]$",
    re.I,
)


def issues(line):
    if "check-doc-text: allow" in line:
        return
    for message, pattern in RULES.items():
        if pattern.search(line):
            yield message
    for match in PHONE.finditer(line):
        if not FICTIONAL_PHONE.match(match[0]):
            yield "phone number"
    for match in EMAIL.finditer(line):
        if not EXAMPLE_HOST.search(match[1]):
            yield "e-mail address outside example domains"


def main():
    if not Path("CLAUDE.md").is_symlink() or os.readlink("CLAUDE.md") != "AGENTS.md":
        sys.exit("error: CLAUDE.md must be a symlink to AGENTS.md")
    if "MIT License" not in Path("LICENSE").read_text(encoding="utf-8"):
        sys.exit("error: LICENSE missing MIT License header")

    # Include new prose before staging and fail if a tracked input cannot be read.
    command = ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
    names = subprocess.check_output([*command, "--", "*.md", "*.mdx", "docs/"])
    paths = {Path(os.fsdecode(name)) for name in names.split(b"\0") if name}
    paths.discard(Path("CLAUDE.md"))  # Already covered by AGENTS.md.
    paths.update([Path("AGENTS.md"), Path("README.md")])
    if not any(path.parts[0] == "docs" and path.suffix in {".md", ".mdx"} for path in paths):
        sys.exit("error: no Markdown found under docs/")

    errors = 0
    for path in sorted(paths):
        try:
            lines = path.read_text(encoding="utf-8").splitlines()
        except (OSError, UnicodeError) as exc:
            sys.exit(f"error: cannot scan {path}: {exc}")
        for number, line in enumerate(lines, 1):
            for message in issues(line):
                print(f"{path}:{number}: {message}", file=sys.stderr)
                errors += 1
    print(f"check-doc-text: scanned {len(paths)} files, violations: {errors}")
    return int(errors > 0)


if __name__ == "__main__":
    sys.exit(main())
