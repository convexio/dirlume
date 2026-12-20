#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

from pathlib import Path
import hashlib,json
root=Path(__file__).resolve().parent
path=root/"evidence/results.json"
data=json.loads(path.read_text())
assert data["passed"]==len(data["checks"])>=42
assert all(row["passed"] for row in data["checks"])
for name,digest in data["sourceSHA256"].items():
    assert hashlib.sha256((root/name).read_bytes()).hexdigest()==digest,name
observations=data["observations"]
assert observations["plain"]["digest"]==observations["copy"]["digest"]
assert observations["resource-a"]["digest"]!=observations["resource-b"]["digest"]
assert observations["mutation-data-mutated-data"]["status"]=="rejected"
assert observations["mutation-resource-mutated-resource"]["status"]=="rejected"
assert observations["symlink"]["status"]=="rejected"
assert observations["mutation-grow-mutated-grow"]["status"]=="rejected"
assert observations["mutation-cancel-mutated-cancel"]["status"]=="cancelled"
assert observations["compression"]["verified"] and observations["compression"]["readbackMatches"]
assert observations["compressed"]["digest"]==observations["uncompressed"]["digest"]
assert all("/Users/" not in text and "/Volumes/" not in text for text in [path.read_text()])
print(f'{data["passed"]} duplicate controls, executed-source hashes and path redaction passed')
