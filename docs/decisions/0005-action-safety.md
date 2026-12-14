# Reversible action capture and evidence boundaries

Status: Accepted safety invariants; staged executor is the working implementation candidate

Date: 2026-10-27

Evidence: [SP-004 results](../spikes/004-action-safety-results.md)

## Context

Fresh identity checks and held descriptors did not make native path-based Trash conditional on the reviewed object. A separate process could replace the leaf before Trash, and new descendants moved with a directory. Staging reduced path exposure but did not freeze existing writers or hard links.

## Decision

Use an explicitly previewed reversible capture protocol as the local 1.0 candidate:

- Establish fresh root/ancestor/object bindings and required content, metadata, manifest and retained-copy preconditions.
- Restrict automatic capture to supported same-volume local scopes. Cross-device rename failure is a refusal, never a copy/remove fallback.
- Persist a unique intended staging location and expected identity before exclusive descriptor-relative rename into an app-controlled namespace.
- Verify captured identity/type and the complete required evidence after capture. Account for expected rename metadata transitions; do not treat changed ctime as either unconditional failure or proof of a harmless self-change.
- Keep mismatched/unresolved capture out of final Trash. Record a held/review state and report that a temporary namespace change occurred.
- Attempt rollback/restoration only with exclusive no-overwrite semantics. A collision preserves both objects and requires review.
- Keep known live writers, multiply linked regular files, changing directories, unsupported providers and unresolved metadata out of automatic final Trash. Review must state the quiescence assumptions and residual race.
- Record actual native Trash locations. A pre-persisted bookmark may add recovery evidence but must resolve without implicit UI/mounting and pass fresh validation.
- Reconcile prepared, captured, completed and uncertain operations using observations. Never replay a mutation solely because its completion journal is missing.
- Preserve partial outcomes and stop scheduling new operations after cancellation.

Preserve the original preflight token as history. After successful capture, validate stable identity/type plus the complete required content/metadata/manifest evidence while accounting for the recorded rename transition. Only then establish a separate fresh captured baseline for final preflight. Do not erase the old token, require byte-equal pre-rename ctime, or classify every ctime change as harmless; unexplained or ambiguous deltas remain held for review.

## Guarantees and limits

Post-capture verification can reject a captured replacement before final Trash; it does not undo the fact that capture temporarily moved that replacement. Exclusive rollback can fail when the source name has been occupied, so held recovery is a required state.

App-controlled staging is a namespace assumption, not an immutable snapshot or defense against arbitrary same-user tampering. Open descriptors and later-created hard links can still mutate contents. O_UNIQUE is not a persistent uniqueness or content-freeze lease.

Without an actual result location or a successfully revalidated recovery hint, a crash after native Trash may remain outcomeUnknown. A bookmark resolved that window locally but is not a universal recovery contract.

## Consequences

Revise the original preflight-only action promise and acceptance cases to distinguish capture, final Trash, observed post-state, held recovery and residual live-filesystem risk. Default bulk cleanup eligibility must be narrower than manual file selection.

The full production protocol remains gated on SP-007 content integration, signed-app/privacy and provider/filesystem behavior, durability/fault testing, and implementation resource bounds. Permanent deletion remains outside 1.0.
