# Restic compatibility and evidence boundaries

Status: Proposed; native regex candidate blocked by expanded conformance evidence

Date: 2026-10-27

Evidence: [SP-003 results](../spikes/003-restic-fidelity-results.md)

## Context

The initial investigation measured restic 0.19.1 on macOS arm64 through an isolated repository corpus and a native Swift matching prototype. It answered important local semantics without establishing the full version/backend/cloud/import surface.

## Working decision

Use restic 0.19.1 as the initial version-pinned conformance baseline. Keep other versions explicitly unverified until measured; production support is a declared compatibility matrix rather than an unrestricted minimum-version assumption.

Keep evaluator implementation open. The prototype's 142 static examples support only their narrow feasibility boundary: the expanded pinned Go comparison found semantic mismatches, so the current Foundation-regex implementation is rejected for production policy evaluation. Compare a faithful Go-semantics Swift parser/matcher with a bounded pinned helper and gate either on declared conformance, error and resource/cancellation behavior.

Keep normalized form/JSON, exclusion files and a restricted command import as the working initial inputs. Preserve groups, execution context, source-list modes and explicit sources. Real wrapper-format demand remains an open user-workflow question.

A helper is now an explicit implementation alternative rather than an unnecessary dependency ruled out by the static examples. Repository dry-run commands remain a separate test oracle, not a metadata-only policy evaluator substitute. The wider corpus is correctness evidence, not a production pattern-distribution accuracy estimate.

## Evidence rules

- Select snapshot cohorts using explicit host, tags and exact source set, bound to current definition/mapping revisions.
- Compare offset-aware timestamps as instants rather than strings; invalid or offset-less timestamps leave selection unknown.
- Establish listing scope, recursive traversal, lossless stream completion and successful command completion independently.
- Keep original backup-run outcome unknown unless separate run evidence establishes it.
- Preserve positive presence and actual snapshot absence without claiming that either proves a successful overall backup.
- Encode literal exclusions exactly and evaluate their effects, including explicit-source immunity.
- Keep remote transports, cloud placeholders and cross-filesystem behavior unverified until tested.

## Consequences

No production backend/version range is closed by this decision alone. The full SP-003 charter remains inconclusive with bounded local questions answered. The remaining experiments are listed in its result record and must feed the compatibility declaration before implementation is considered complete.
