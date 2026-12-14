# Action plans and safe execution

Dirlume changes files or backup policy only through an explicit reviewed plan. Scan, classification, duplicate discovery, and backup inspection interfaces cannot execute cleanup actions.

This contract implements R-REC-001 through R-ACT-004 and R-EXPORT-003. SP-004 tests its practical macOS limits.

## Recommendation contract

A recommendation contains the exact proposed action, supporting evidence, applicable rule/adapter versions, confidence, action risk, estimated effects, regeneration requirements, and unresolved conditions.

Recommendations are cleanup, exclude, include, or manual review. Classification and backup evidence are inputs; neither selects actions automatically. User-protected roots and explicitly retained duplicate copies constrain plan generation.

Benefit accounting must deduplicate overlapping rules, nested paths, duplicate groups, and hard links. Show candidate logical/allocated bytes with the accounting method. Do not sum independent estimates into an unsupported reclaimable-space figure.

## Required preview

The preview must show:

- Exact source paths, operation types, and scope boundaries.
- Reversible capture/staging destinations and the possibility of a held item if validation or rollback fails.
- Retained duplicate copies and meaningful content/metadata differences.
- Descendant effects of directory actions and ancestor policy changes.
- Before/after policy intent, exclusion kind, and access prerequisites.
- Estimated counts/bytes, uncertainty, regeneration needs, and backup evidence.
- Recovery behavior and operations that require manual adoption.

Changes to a target, retained copy, policy, or meaningful effect create a new plan version. Execution is bound to the reviewed version, not the current UI selection.

## Supported operations

| Operation | Execution boundary | Recovery and reassessment |
| --- | --- | --- |
| Move to Trash | Reviewed reversible same-volume capture, post-capture verification, then native Trash within supported local scopes | Persist staging intent and actual returned Trash location; restore exclusively or retain for review |
| Duplicate cleanup | Same Trash operation, with explicit retained-copy preconditions | Revalidate retained and removable content before acting |
| Time Machine item exclusion change | Supported user-level mutation after current policy and access validation | Record prior owned/item state; re-read effective policy; inverse only when applicable |
| Ancestor/fixed-path/volume policy proposal | Precise plan and manual instructions when broader change or privilege is required | No success claim until external adoption is reassessed |
| Restic exclusion export | Selected output location, generated file and adoption instructions | Preserve current configuration; adoption is external and explicitly unconfirmed |

No permanent-delete operation is part of 1.0. Moving files to Trash may retain their storage allocation. Existing backups and snapshots can also retain blocks after local cleanup.

Cloud-managed items and package internals require explicit handling. Default bulk cleanup must not propose deleting online-only cloud originals or individual files inside stateful document libraries. Removing a cloud file can propagate deletion to other devices; it must never be described as merely evicting its local cache.

## Revalidation

Before each operation:

1. Resolve the selected scope and current ancestor chain without following an unexpected replacement symlink.
2. Compare volume/object identity, type, available change token, and relevant flags with the plan.
3. Verify directory scope and relevant descendants have not changed in a way that invalidates the reviewed effects.
4. Revalidate duplicate content and retained-copy existence when applicable.
5. Re-read backup policy preconditions for policy operations.
6. Refuse changed, inaccessible, disconnected, or ambiguous targets before capture. If already captured, hold and report the item for review rather than sending it to final Trash.

Use fresh filesystem observations for these checks. Foundation URL resource values can be cached across a mutation; reusing the scanned URL's cached values is not revalidation. Clear cached resource values or create a fresh metadata query, then use descriptor-relative/native checks under the SP-004 race contract.

Do not use path-string prefix checks as containment proof. Normalize selection overlap while preserving filesystem case/Unicode semantics.

SP-004 demonstrated that a replacement after preflight can be moved by native path-based Trash despite a held descriptor. Preflight alone does not implement an atomic compare-and-Trash operation.

## Reversible capture boundary

The local 1.0 candidate uses an operation-specific private staging directory on the same volume. Persist its location and expected identity before an exclusive descriptor-relative rename, then validate the captured object and required content/metadata/descendant manifest before final Trash. Cross-device failure is a refusal, never an implicit copy/remove fallback.

Registered staging/recovery roots and the active index/journal are protected engine state. Refuse recursive/self capture and cleanup selections that would contain their own staging destination or active recovery evidence. This protection follows registered identities/locations, not a basename heuristic.

Capture can itself temporarily move an unexpected replacement. Post-capture mismatch prevents final Trash but requires an observed held/recovery result. Rollback is exclusive: if the original name is occupied, preserve both objects and report the held location.

Account explicitly for metadata changes caused by the app's own rename. Preserve the old token and validate stable identity/type plus full required evidence; only then create a fresh captured baseline. Unexplained deltas cannot be dismissed as self-induced ctime changes.

Staging is an app-controlled namespace assumption, not a content snapshot or protection against arbitrary same-user tampering. Held writers and hard-link aliases can still mutate content; O_UNIQUE is only an initial guard. Known active writers, multiply linked regular files, changing manifests, unsupported providers and unresolved metadata prevent automatic final Trash and require review. State the quiescence assumptions and preserve reversible recovery rather than promising exact-at-preview content.

## Execution and journal

Persist plan and operation state before mutation. Record each operation's start, result, observed post-state, errors, and recovery reference. After success, invalidate affected aggregates, classification, hashes, and coverage conclusions as appropriate.

Cancellation stops scheduling new operations and lets an in-flight native operation reach a recorded outcome. Never report an entire plan as successful when some operations failed, were skipped, or have an unknown result.

On launch, reconcile unfinished phases against observable source/staging/Trash/policy state. A crash after a mutation but before journal completion must not cause a blind replay. A predeclared stage can establish stagedObservedNeedsReview; without a final location or revalidated hint, native Trash may remain outcomeUnknown.

An optional pre-persisted bookmark can help locate a moved item, but must resolve without implicit UI/mounting and pass fresh identity/content checks. One local successful bookmark recovery does not establish packaged-app/provider parity or power-loss durability. SIGKILL tests do not replace durable database/directory flush testing.

Directory deletion plans must account for nested selections and newly appearing files. Content changes that invalidate a duplicate result require a new analysis/preview.

## Recovery

Record actual Trash destinations, not an assumed Trash path. Restoration must handle original-path collisions and unavailable volumes explicitly.

Policy recovery uses recorded prior state only for changes Dirlume can safely attribute and reverse. Removing a sticky exclusion cannot override an ancestor exclusion. The user-visible result describes effective policy rather than only the mutation command's exit status.

Restic exports do not mark the imported definition as changed. Users must adopt/reimport or explicitly confirm a new definition and reassess it.

## Export contract

Markdown and JSON reports describe the selected evidence generation and unresolved observations. JSON has independent schema versions for report, backup definition, and action-plan interchange.

Exclusion-file generation must escape literal pattern characters correctly, preserve intended scope, and reject unrepresentable paths rather than broadening a match. Line-break and environment-expansion edge cases require explicit treatment. Credential values, embedded repository passwords, and command diagnostics containing secrets must be redacted.

Before describing a restic exclusion as effective, account for explicit-source immunity and the current policy groups. If the target is itself an explicitly supplied file source, generating a matching exclusion can be a no-op; show that result and propose the necessary source-definition change.

A redacted report must preserve distinctions needed to interpret findings without exposing original paths. Exported action plans are inert data; importing one requires current validation and a new local review.
