# Action validation and recovery investigation results

Spike: [SP-004](004-action-safety.md)

Status: Inconclusive for the full production action boundary; local race, staged-capture, refusal and recovery semantics answered

Date: 2026-10-27

## Result

Fresh preflight followed by a native path-based Trash call is insufficient to promise that the reviewed object will be moved. A separate process replaced the leaf after validation while the probe held the original file descriptor. FileManager.trashItem moved the replacement; the original descriptor still referred to the reviewed object.

A directory child added after manifest validation also moved with the directory. Same-volume staging narrows namespace exposure and supplies a known journal location, but does not freeze content. Existing file descriptors and hard-link aliases still modified staged files.

The practical 1.0 candidate is a reversible, explicitly previewed same-volume capture, post-capture verification and collision-safe recovery protocol. Unexpected capture or changed/unresolved content must be held for review rather than sent to Trash. Exact-at-preview or transactional-freeze claims are unsupported.

## Environment and reproduction

| Item | Observed setup |
| --- | --- |
| OS | macOS 27.0.1, build 26A434 |
| Architecture and compiler | arm64, Swift 6.4, Swift 6 language mode, macOS 27.0 target |
| Privilege | Ordinary logged-in user; no sudo or service registration |
| Data | New uniquely named local APFS fixtures |
| Volume test | Separately created 256 MiB APFS sparse image |
| Native Trash | Only newly created owned fixture items, restored individually |

Commands are in the [harness README](../../spikes/sp004-action-safety/README.md). Retained observations, verification checks and source/artifact hashes are linked there. The experiment did not change real backup destinations, user content, privacy grants, or other Trash items.

The Swift probe has 22 controlled case records and five SIGKILL windows. Its verifier passed 135 measurement/source-binding/recovery controls. Native Trash fixtures were recovered before removing the temporary roots. The image was detached and removed.

## Identity and namespace observations

| Controlled case | Observed result | Consequence |
| --- | --- | --- |
| Replace a leaf before revalidation | Fresh object identity/token changed | Reject stale target |
| Replace final leaf with a symlink | O_NOFOLLOW rejected it with ELOOP | Validate the final component without following |
| Replace an ancestor with a symlink | Final-only O_NOFOLLOW opened the replacement ancestor's item | Final-only protection is insufficient |
| Hold the original parent descriptor | openat still named the original object after ancestor rename | Anchor each intended directory component |
| O_RESOLVE_BENEATH escape | ../outside was rejected; inside lookup succeeded | Use supported beneath/no-follow constraints and validated relative components |
| Detach volume and reuse its former mount path | An impostor existed at the same string path, but device/object and volume UUID differed | Existence/path equality does not authorize action |
| Attempt cross-device staging rename | EXDEV, with source preserved and no destination | Never fall back silently to copy/remove |

No path-prefix string check is proposed as production containment. The probe's ownership guard is limited to synthetic fixtures.

## Directory and duplicate preconditions

A same-size child overwrite left the directory root token unchanged while the descendant manifest changed. A new child also changed the manifest. Root identity/mtime alone therefore cannot validate a reviewed directory action.

The retained-copy fixture initially had identical data. Mutating the keeper to equal-length different content changed its hash and fresh token; deleting the keeper produced ENOENT. Both cases invalidate duplicate cleanup rather than selecting another keeper automatically.

For feasibility only, the probe streamed a 16 MiB data fork with a 512 KiB buffer in three trials. It also measured three fresh native metadata manifests of 1,000 files. The raw durations vary with concurrent work and are retained in the evidence; they do not establish production budgets or a complete resource-fork-aware duplicate algorithm.

SP-007 supplies the full content/metadata contract. The manifest is an observation over an interval, not a filesystem snapshot.

## Capture and rollback observations

The staged alternative uses an operation-specific private directory on the same filesystem and renameatx_np with RENAME_EXCL through held parent/staging descriptors.

- When replacement occurred before capture, the rename captured that replacement. Post-capture identity verification rejected it before final Trash.
- With the original name still free, an exclusive rollback restored the captured replacement.
- When another owned fixture occupied the original name, exclusive rollback returned EEXIST and preserved both the staged item and the occupant.
- A valid capture preserved identity/content through post-check, native Trash, returned-URL lookup, and restoration.
- Rename changed ctime in the valid fixture. Comparing the full pre-capture token byte-for-byte after a deliberate rename would reject the app's own transition. Validate identity/type/content and the explicitly expected transition, without treating the self-induced change as proof that no concurrent change occurred.

Keep the original token and establish a separate fresh captured baseline only after the required post-capture checks succeed. Final preflight compares that baseline with fresh observations. An unexplained metadata delta is held for review rather than normalized away.

Private staging is an app-controlled namespace assumption, not protection from every process running as the same user. An unexpected capture is already a temporary namespace change and must be reported/recovered, not described as a rejected action with no side effects.

## Content is not frozen

An existing writable descriptor changed a file after it was renamed into staging. A hard-link alias did the same. Both changed the staged content digest.

O_UNIQUE initially opened a single-link file and rejected an already multiply linked file with errno 107. While the original unique-open descriptor remained held, a previously open writer still changed its contents and a new hard link could be created. It is an initial lookup/link-count guard, not a content freeze or durable uniqueness lease.

Known active writers, multiply linked regular files, unresolved content/metadata, or changing directory manifests must prevent automatic final Trash and route to review. The normal bulk boundary needs a declared quiescence assumption and reversible handling. No observed API supplies an atomic compare-identity-and-Trash operation.

## Native Trash and restoration

The local native operation returned the actual Trash URL and preserved file identity. A second attempt using the now-missing source was rejected. Restoration to an occupied original path failed with Cocoa error 516; both items remained intact. After moving the owned collision aside, restoration succeeded.

The pipeline cancellation fixture completed one operation, scheduled no later operations, and preserved the remaining two items. The first owned Trash item was then restored.

The [Apple Trash API](https://developer.apple.com/documentation/foundation/filemanager/trashitem%28at%3Aresultingitemurl%3A%29) documents that the final Trash name can change, which is why the returned URL rather than an assumed filename is retained.

## Process crash and journal reconciliation

| Forced SIGKILL point | Durable observation available to the reconciler | Result |
| --- | --- | --- |
| Before mutation | Started journal, original identity/content still at source | notAppliedObserved; no automatic replay |
| After capture before completion journal | Predeclared staging location with matching identity/content | stagedObservedNeedsReview |
| After native Trash before result journal, no bookmark | Started journal, missing source, no known result location | outcomeUnknown |
| Same native Trash window with a pre-persisted bookmark | Bookmark resolved moved item; fresh identity/content matched | succeededObservedFromBookmark in this local case |
| After result journal | Recorded actual Trash location with matching item | succeededObserved |

The bookmark was stale after relocation. It was resolved without UI or volume mounting and was never treated as authorization without fresh checks. This result supports an optional recovery hint, not a universal guarantee. [Apple bookmark resolution options](https://developer.apple.com/documentation/foundation/nsurl/bookmarkresolutionoptions)

For test cleanup only, the harness writes a private oracle containing the actual returned Trash URL. Reconciliation fixes its outcome without consulting that oracle; only afterwards does the harness use it to recover owned fixtures. That oracle is not a proposed production source of evidence.

The journal uses atomic file replacement in this experiment. SIGKILL is not power-loss testing and does not establish fsync/database durability guarantees.

## Time Machine mutation race

The fixture initially permitted a child. A simulated external change excluded its parent before the planned child inclusion. The child mutation returned OSStatus 0 while effective exclusion stayed true. Clearing the owned parent restored the baseline.

A preflight observation does not supply compare-and-swap semantics for policy writes. Read and report effective post-state, preserve external/inherited changes, and keep inverse-policy recovery conditional on attributable current state. Do not silently remove an ancestor to achieve the requested child outcome.

## Proposed 1.0 boundary

The [decision record](../decisions/0005-action-safety.md) specifies:

1. Preview capture location/effects, exact targets, known risks, retained copies and recovery behavior.
2. Restrict automatic capture to supported same-volume local scopes with fresh anchored checks and established complete evidence.
3. Persist an operation-specific staging destination and expected identity before an exclusive descriptor-relative capture.
4. Verify the captured identity/type and complete required content/metadata/manifest evidence; reject final Trash on mismatch or unresolved state.
5. Hold unexpected capture for review, with exclusive rollback only when the original path remains free.
6. Route known writers, linked regular files and mutable/unresolved scopes to manual review; do not claim quiescence has been proved by staging or O_UNIQUE.
7. Record actual final Trash locations and optional recovery bookmarks, then reconcile interruption without blind replay.
8. Keep content/identity races and unavailable evidence visible; retain reversible recovery rather than introducing permanent deletion.

## Remaining validation

| Gap | Smallest continuation |
| --- | --- |
| Packaged application privacy/Trash/bookmark behavior | Repeat the native cases under the final Developer ID identity and access lifecycle |
| Provider/remote/other-filesystem Trash | Controlled owned fixtures with actual destination and restore behavior |
| Disconnect during in-flight native Trash | A controlled removable destination with fault injection; the measured test detaches before preflight |
| Power-loss durability | Specify/fsync the database and directory protocol, then test abrupt storage/process failure |
| Complete content/metadata capture | Integrate SP-007 and re-run fork/xattr/ACL and retained-copy cases |
| Production boundedness and failure handling | Implement the selected protocol with per-entry errors, cancellation and non-replaying recovery |

The full charter remains inconclusive for these gates. The local observations invalidate the simpler preflight-only guarantee and support a more precise reversible action contract now.
