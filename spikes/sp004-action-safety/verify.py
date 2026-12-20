#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Verify retained action-safety observations, source bindings and recovery."""
import argparse
import errno
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent
EVIDENCE = ROOT / "evidence"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--record-manifest", action="store_true")
args = parser.parse_args()
j = json.loads((EVIDENCE / "observations.json").read_text())
v = json.loads((EVIDENCE / "volume.json").read_text())
checks = []


def check(name, condition):
    assert condition, name
    checks.append(name)


check("non-root observation", j["suite"]["euidIsRoot"] is False)
check("all Trash fixtures recovered before deleting fixture roots", j["ownedFixturesRecoveredBeforeCleanup"])
check("no retained Trash items", j["suite"]["retainedTrashCount"] == 0)
rows = {item["name"]: item["observed"] for item in j["suite"]["records"]}
check("all 22 controlled cases retained", len(rows) == 22)
for name, row in rows.items():
    check(name + ": no unexpected fixture error", "error" not in row)
expected_true = {
    "target-replacement-rejected": ["identityChanged", "freshTokenChanged", "replacementPreserved"],
    "final-symlink-rejected": ["identityChanged", "outsidePreserved"],
    "ancestor-symlink-detected-with-descriptor-walk": ["finalOnlyFollowedReplacementAncestor", "walkRejectedSymlink", "boundParentStillNamesOriginal"],
    "directory-root-token-misses-descendant-content-change": ["directoryRootUnchanged", "manifestChanged"],
    "directory-addition-invalidates-manifest": ["manifestChanged"],
    "retained-copy-content-change-rejected": ["initialPairWasEqual", "sameLength", "retainedHashChanged", "freshTokenChanged", "removableCopyPreserved"],
    "retained-copy-missing-rejected": ["beforeExisted", "rejectMissing"],
    "held-descriptor-mutation-survives-staging": ["sameBoundObject", "stagedHashChanged"],
    "hardlink-mutation-survives-staging": ["sameIdentity", "stagedHashChanged"],
    "unique-open-is-not-a-content-freeze": ["initialUniqueOpen", "existingWriterStillWrites", "hashChanged"],
    "resolve-beneath-rejects-scope-escape": ["insideOpenSucceeded", "escapeOpenRejected"],
    "stage-capture-postcheck-rejects-replacement": ["postcheckRejected", "replacementPreserved"],
    "valid-stage-postcheck-trash-restore": ["capturedIdentityAndDigestMatch", "trashIdentityAndDigestMatch", "restoredToOriginal"],
    "stage-rollback-collision-preserves-both": ["collisionPreserved", "stagedOriginalPreserved"],
    "nested-selection-components": ["childContained", "similarPrefixNotContained", "normalizedEscapeNotContained"],
    "native-trash-and-collision-recovery": ["sourceAbsentAfterTrash", "resultURLReturned", "identityPreserved", "bothPreserved", "alreadyTrashedSourceRejected"],
    "native-trash-race-demonstration": ["heldDescriptorStillOriginal", "separateInterferenceProcess", "trashMovedReplacementNotReviewedObject", "reviewedOriginalPreserved", "replacementRestored"],
    "cancellation-stops-new-operations": ["unscheduledTargetsUnchanged", "allOwnedItemsRestored"],
    "directory-addition-after-validation-moves-unreviewed-child": ["manifestChangedAfterValidation", "newChildMovedByNativeTrash", "bothChildrenRestored"],
}
for name, keys in expected_true.items():
    for key in keys:
        check(name + ": " + key, rows[name][key] is True)
check("leaf nofollow rejected symlink with ELOOP", rows["final-symlink-rejected"]["openNoFollowResult"] == -1
      and rows["final-symlink-rejected"]["openNoFollowErrno"] == errno.ELOOP)
check("missing keeper is ENOENT", rows["retained-copy-missing-rejected"]["freshLookupErrno"] == errno.ENOENT)
check("held writer changed six bytes", rows["held-descriptor-mutation-survives-staging"]["writtenBytes"] == 6)
unique = rows["unique-open-is-not-a-content-freeze"]
check("unique open did not prevent new hardlink", unique["laterHardlinkCreationResult"] == 0)
check("multiply linked unique open failed", unique["multiplyLinkedUniqueOpenResult"] == -1
      and unique["multiplyLinkedUniqueOpenErrno"] != 0)
check("exclusive captured rename and collision-free rollback succeed",
      rows["stage-capture-postcheck-rejects-replacement"]["captureResult"] == 0
      and rows["stage-capture-postcheck-rejects-replacement"]["rollbackResult"] == 0)
check("rename ctime observation retained without assuming timestamp granularity",
      type(rows["valid-stage-postcheck-trash-restore"]["renameChangedCTime"]) is bool)
rollback = rows["stage-rollback-collision-preserves-both"]
check("exclusive rollback refuses existing name", rollback["captureResult"] == 0
      and rollback["rollbackResult"] == -1 and rollback["rollbackErrno"] == errno.EEXIST)
policy = rows["policy-concurrent-ancestor-change"]
check("policy baseline accessible and eligible", policy["before"] is False)
check("policy operations accepted", all(policy[key] == 0 for key in
      ["externalParentStatus", "childMutationStatus", "parentCleanupStatus"]))
check("successful child inclusion still effectively excluded", policy["effectiveAfter"] is True)
check("policy fixture parent cleared", policy["effectiveAfterCleanup"] is False)
check("restore refused overwrite with Cocoa file-exists error",
      rows["native-trash-and-collision-recovery"]["collisionError"] == {"domain": "NSCocoaErrorDomain", "code": 516})
check("restored native Trash content", rows["native-trash-and-collision-recovery"]["restoredContent"] == "reviewed")
check("cancelled remaining scheduled targets", rows["cancellation-stops-new-operations"]["outcomes"] == ["succeeded", "cancelled", "cancelled"])
for name in ["digest-cost", "manifest-cost"]:
    row = rows[name]
    check(name + ": three finite trials", len(row["milliseconds"]) == row["trials"] == 3
          and all(0 < value < 60000 for value in row["milliseconds"]))
check("bounded digest buffer", rows["digest-cost"]["readBufferBytes"] == 512 * 1024
      and rows["digest-cost"]["bytes"] == 16 * 1024 * 1024)
check("manifest measured 1000 entries", rows["manifest-cost"]["entries"] == 1000)
phases = {row["killPhase"]: row for row in j["crashCases"]}
expected = {
    "before-mutation": "notAppliedObserved",
    "after-staging": "stagedObservedNeedsReview",
    "after-mutation-before-result": "outcomeUnknown",
    "after-mutation-with-bookmark": "succeededObservedFromBookmark",
    "after-result-journal": "succeededObserved",
}
for phase, outcome in expected.items():
    row = phases[phase]
    check(phase + ": forced SIGKILL", row["workerSignal"] == 9)
    check(phase + ": evidence-based reconciliation", row["outcome"] == outcome)
    check(phase + ": no blind replay", row["blindReplayAttempted"] is False)
    check(phase + ": owned item recovered", row["ownedTrashRecovered"] and row["sourceExistsAfterCleanup"])
check("known staging reconciled without private oracle", phases["after-staging"]["cleanupUsedSeparateOracleAfterInterpretation"] is False)
check("unknown native Trash gap uses oracle only for test cleanup", phases["after-mutation-before-result"]["cleanupUsedSeparateOracleAfterInterpretation"] is True)
check("prepersisted bookmark resolved moved item with fresh checks", phases["after-mutation-with-bookmark"]["bookmarkResolvedMovedItem"] is True)
check("stale bookmark is evidence not fresh authorization", phases["after-mutation-with-bookmark"]["bookmarkWasStale"] is True)
check("isolated image created attached detached", v["imageCreationExit"] == v["attachExit"] == v["detachExit"] == 0
      and v["ownedImageDetached"])
check("cross-device staging refused", v["crossVolumeRenameErrno"] == errno.EXDEV)
check("cross-device refusal preserved source", v["crossVolumeSourcePreserved"] and v["crossVolumeDestinationAbsent"])
for key in ["existsAtReusedPath", "identityChanged", "volumeUUIDChanged", "impostorPreserved", "actionRejected"]:
    check("disconnected/reused mount path: " + key, v["observation"][key] is True)
for filename in ["observations.json", "volume.json"]:
    record = json.loads((EVIDENCE / filename).read_text())
    for name, expected_hash in record["sourcesSHA256"].items():
        check(filename + ": executed-source " + name,
              hashlib.sha256((ROOT / name).read_bytes()).hexdigest() == expected_hash)
    raw = (EVIDENCE / filename).read_text()
    check(filename + ": path redaction", "/Users/" not in raw and "/Volumes/" not in raw)
verification = {"passed": len(checks), "checks": checks}
(EVIDENCE / "verification.json").write_text(json.dumps(verification, indent=2) + "\n")
paths = [ROOT / name for name in ["Probe.swift", "run.py", "volume.py", "verify.py"]] + [
    EVIDENCE / name for name in ["observations.json", "volume.json", "verification.json"]]
manifest = {"schemaVersion": 1, "sha256": {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
                                          for path in paths}}
manifest_path = EVIDENCE / "run-manifest.json"
if args.record_manifest:
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
else:
    retained = json.loads(manifest_path.read_text())
    assert retained == manifest, "Retained source/evidence manifest changed"
print(json.dumps({"checks": len(checks), "passed": len(checks), "manifest": "recorded" if args.record_manifest else "verified"}))
