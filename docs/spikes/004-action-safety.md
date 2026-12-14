# SP-004 action validation and recovery

Status: Inconclusive for the full production boundary; local investigation completed

Results: [Action validation and recovery findings](004-action-safety-results.md)

Timebox: 2 engineering days

Dependency: SP-002 identity and scope contracts

## Decision to make

Choose a practical validation/mutation strategy and define truthful limits for Trash actions, directory cleanup, duplicate retention, policy changes and crash recovery.

## Questions

1. How can replacement symlinks, ancestor changes and target replacement be rejected before native Trash operations?
2. What residual race remains between validation and a path-based mutation?
3. How should directory-content changes invalidate a reviewed plan?
4. Can retained duplicate content be revalidated within acceptable I/O cost?
5. Which states can be reconciled after a crash, and when must an operation remain outcomeUnknown?
6. Which Trash/policy reversals can be supported without overwriting unrelated changes?

## Experiments

Use disposable roots and an interference process to rename/replace targets, switch ancestors to symlinks, add descendants, mutate retained copies and disconnect test volumes between preview, validation and mutation.

Compare descriptor-relative validation and native Trash behavior. Evaluate a staging/quarantine approach only if it improves safety without creating cross-volume copies or misleading recovery promises.

Crash or terminate the harness before/after journal persistence and mutation. Reconcile observed state without replaying an uncertain action. Test Trash destination recording, original-path collisions, nested selections and already-trashed targets.

Using the SP-001 isolated policy fixture, test direct item changes with remaining inherited exclusions and concurrent external policy changes. Keep proposed restic adoption separate from export success.

## Required evidence

- Threat/interference cases and observed outcomes under the chosen strategy.
- Exact preconditions, invalidation rules and residual race limits.
- Directory-plan and duplicate-retention validation costs.
- Journal state transitions and recovery/reconciliation examples.
- Supported restoration/inverse-policy cases and explicit failures.

## Completion criteria

Known replacement and stale-plan cases cannot produce an unattended wrong-target operation. The specification describes any remaining live-filesystem limits. Partial/unknown outcomes persist across restart, and recovery never overwrites a collision silently.

## Specification updates

Update actions-and-safety.md, domain-model.md, R-ACT-001 through R-ACT-004, duplicate execution prerequisites, AC-ACT-001 through AC-ACT-004 and AC-DUP-003.
