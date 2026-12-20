#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Check the semantic counterexamples retained by the SP-001 experiment."""
import json
from pathlib import Path
import sys

path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).parent / "evidence" / "observations.json"
report = json.loads(path.read_text())
assert not report["environment"]["effectiveUIDIsRoot"], "This experiment requires an ordinary user"
checks = 0
for run in report["runs"]:
    assert not run.get("failed"), run
    entries = {(entry["phase"], entry["entry"]): entry for entry in run["observations"]}
    expected = {
        ("baseline", "ordinary"): False,
        ("direct-sticky", "direct"): True,
        ("ancestor-sticky", "parent"): True,
        ("ancestor-sticky", "parent/child"): True,
        ("child-inclusion-under-excluded-parent", "parent/child"): True,
        ("ancestor-cleared", "parent/child"): False,
        ("sticky-after-rename", "renamed"): True,
        ("sticky-cleared", "renamed"): False,
    }
    for key, excluded in expected.items():
        assert entries[key]["nativeExcluded"] is excluded, (run["mode"], key)
        assert entries[key]["resourceExcluded"] is excluded, (run["mode"], key)
        checks += 2
    inherited = entries[("ancestor-sticky", "parent/child")]
    assert inherited["stickyAttributeSize"] == -1 and inherited["stickyAttributeErrno"] == 93
    for key, error in [(('denied-ancestor', 'denied/child'), 13), (('nonexistent', 'absent/child'), 2)]:
        entry = entries[key]
        assert entry["lstatResult"] == -1 and entry["lstatErrno"] == error
        assert entry["readAccessResult"] == -1 and entry["readAccessErrno"] == error
        assert entry["nativeExcluded"] is False and entry["resourceExcluded"] is False
        checks += 3
    assert all(mutation["OSStatus"] == 0 for mutation in run["mutations"])
    commands = {command["name"]: command for command in run["commands"]}
    denied = commands["isexcluded-denied"]
    assert denied["exitCode"] == 0 and denied["propertyList"][0]["IsExcluded"] == 0
    checks += 3
    for name in ["latestbackup", "listbackups"]:
        command = commands[name]
        if not command["timedOut"] and command.get("exitCode") == 0:
            assert command["stdoutLineCount"] > 0 and command["stdoutTimestampOnlyLines"]
        elif not command["timedOut"]:
            assert command["stderr"], "Failed query needs diagnostic evidence"
        assert "stdout" not in command, "Do not retain the host's backup dates"
        checks += 1
serialized = path.read_text()
assert "/Users/" not in serialized and "/Volumes/" not in serialized
checks += 1
print(f"{checks} semantic/redaction checks passed across {len(report['runs'])} launch modes")
