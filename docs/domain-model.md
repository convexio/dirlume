# Dirlume domain model

The model separates observations from conclusions. A filename, rule match, policy decision, or historical snapshot entry must not silently become proof that deleting an item is safe or that its current content is protected.

These are conceptual contracts, not a finalized SQLite schema. SP-002, SP-003, SP-004, and SP-007 refine their representation before implementation.

## Filesystem observations

| Entity | Essential information |
| --- | --- |
| ScanSession | ID, generation, selected roots, options, start/end, lifecycle, completeness and errors |
| ScanRoot | Access reference, volume association, boundary policy, overlap associations |
| VolumeObservation | Volume UUID where available, mount/session identity, identifier kind/validity, filesystem type, capabilities and collection time |
| FileEntry | Entry ID, parent ID, original filesystem name bytes plus display text, type, scan generation, file-identity reference |
| FileIdentity | Volume/mount-session association, filesystem object ID and identifier kind/validity where available, link count, observed change token |
| FileObservation | Separately named data-fork and total logical/allocated bytes, measurement source/availability, timestamps, flags, accessibility, package/cloud state, observation time |
| DirectoryAggregate | Descendant counts, byte measures, completeness, attribution method and generation |

An entry is a path occurrence. An identity represents the underlying filesystem object during the observation interval. Multiple entries may refer to one identity. APFS clones are distinct objects that may share storage.

Identity is evidence for revalidation, not durable authorization. IDs can be reused, volumes can be replaced, and paths can be renamed. Opaque Foundation resource/volume identifiers must not be treated as persistent across system restarts. Persist the identifier kind and its validity boundary separately from a durable volume UUID where available. After relaunch or remount, rebind persisted observations using fresh metadata before hash reuse or action validation; a matching cached identifier alone is insufficient.

Change tokens combine available identity, type, size, modification/change timestamps, and relevant flags; absence of a useful token reduces confidence. Directory changes and content changes need separate invalidation treatment.

Size plus mtime is insufficient: local tests restored mtime after a same-size overwrite while ctime changed. Native st_gen was zero in the tested APFS fixture. Foundation generation evidence is scoped to data-fork changes and does not alone validate resource forks or metadata; APFS fileContentIdentifier can also remain unchanged across an overwrite and cannot replace a digest.

Default explorer logical bytes use the reported total file size, including resource-fork content; default allocated bytes use reported total allocation. Retain data-fork length and allocation separately. In the measured APFS fixture, fileSize/st_size reported only the data fork, totalFileSize included the resource fork, and st_blocks multiplied by 512 included its allocation. These measures must not be substituted for each other without an explicit supported fallback.

Measurement source and definition are part of each value. Native fork totals and Foundation total values agreed in the measured fork fixture, but Foundation documents possible metadata contribution. Their equivalence for other extended attributes/metadata is unverified. Aggregation/fallback must not silently combine incompatible definitions; preserve a separate bucket or unknown contribution when compatibility is not established.

Unavailable measures remain unknown, not zero. Neither total logical nor allocated size is named reclaimable bytes. Directory totals preserve their measure and attribution method so users can distinguish path totals from unique-object totals. Restic node size comparisons use the separately named data-fork length.

Overlapping roots are deduplicated by entry occurrence before object-level hard-link attribution. An additive unique-object projection uses a deterministic representative entry per selected scope and labels other aliases as non-owning contributions. Directory structural size remains separate from descendant content totals.

Name comparison is a volume capability. Preserve filesystem-returned name bytes, not only the originally requested spelling or a presentation String. The continuation measured distinct case names on case-sensitive APFS, case folding on HFS+, and decomposed HFS+ enumeration. Swift String canonical equivalence is not a universal filesystem identity key. Unsupported properties such as HFS+ isSparse remain nullable/unknown, not false.

Scan lifecycle: queued, running, completed, cancelled, failed, interrupted. Completeness is tracked per scope as well as per session; a completed task can still contain inaccessible descendants.

## Classification and duplicates

| Entity | Essential information |
| --- | --- |
| ContextObservation | Ecosystem/application owner, root, supporting markers, bounded inspection results |
| ClassificationEvidence | Entry, rule/pack versions, category, owner confidence, separate modification/regeneration evidence and trust/freshness, action risk, exceptions |
| ContentFingerprint | Identity/change token, algorithm/version, sampled ranges, observed bytes and validity |
| ContentDigest | Identity/change token, content-definition version, full digest and completed read evidence |
| DuplicateGroup | Compatible full-content digests, member entries, metadata differences, verification interval |

Classification categories: rebuildable output, reacquirable dependency/download, disposable cache candidate, temporary artifact, application state, user/important data, unknown.

Confidence: high, medium, low, with stated supporting and conflicting evidence. These labels are not probabilities. Action risk is separate: a strongly identified artifact can still have expensive regeneration or operational consequences.

The local content contract is dirlume-forks-v1: SHA-256 over a version header and tagged UInt64 big-endian lengths plus logical data/resource bytes. Absent and empty logical resource forks both have zero length. [SP-007](spikes/007-duplicate-content-results.md) verifies the frame independently and keeps metadata compatibility separate from content equality.

ACLs, ownership/mode, Finder information/tags, flags, application xattrs, provider state and package context constrain retained-copy eligibility. Unknown/unsupported metadata or meaningful differences require review; content equality is not interchangeability. Unsupported fork offsets or compression/provider semantics remain unknown rather than truncated. Hash reuse needs resource-aware change evidence, not just a data-fork generation identifier.

## Backup definitions and observations

| Entity | Essential information |
| --- | --- |
| BackupDefinition | ID/version, adapter/version, imported source provenance, sources, policy, execution context, destination reference |
| AuditQueryObservation | Operation/interface, launch/signing context, access/existence preflight, raw reported value, natural exit/signal/timeout, output completeness and collection interval |
| DestinationObservation | Identity, reachability, locality, source/physical failure-domain relationship, topology provenance, independence confidence and collection time |
| PolicyObservation | Entry/scope, definition version, eligible/excluded/outsideScope/unknown, source query observations, access/existence preflight, reason, origin and collection time |
| SnapshotObservation | Repository/destination, snapshot ID, host/tags/sources, snapshot time, listing scope/time/completeness, and separately evidenced backup-run outcome |
| SnapshotEntryEvidence | Mapped entry/path, snapshot ID, present/absent/unknown, recorded metadata and mapping provenance |
| ProtectionRequirement | Important roots, ongoing-policy expectation, acceptable definitions/destinations, freshness target, required independent copies |
| CoverageAssessment | Requirement version, evaluated scope, policy/evidence references, result and unresolved reasons |

The normalized restic policy retains separate case-sensitive and case-insensitive pattern groups. Each group preserves ordered CLI patterns, ordered file-supplied patterns, file content/version evidence, and explicit environment bindings. It also retains traversal options and unresolved inputs. A flattened list in argv order is not a faithful policy model.

Snapshot absence is valid only for a complete relevant listing with an established mapping. A listing failure or unmatched host does not establish absence.

Listing completeness and backup-run outcome are independent. Restic can create a snapshot after a partial backup; a later successful listing does not establish that all intended sources were read. Backup-run outcome is unknown unless separate attributable run evidence establishes success or partial/failure. Observed members of a partially created snapshot remain valid presence evidence; an absent member does not by itself explain why it was omitted.

Snapshot time, local scan time, and inspection time are different fields. A refreshed inspection of an old snapshot does not make its content fresh.

Policy and evidence are orthogonal. For example:

| Current policy | Snapshot evidence | Meaning |
| --- | --- | --- |
| Eligible | Unknown | Policy permits backup; presence has not been established |
| Excluded | Present in an old snapshot | Historical copy exists; current policy can leave future changes uncovered |
| Eligible | Absent from relevant complete snapshot | Intended coverage and observed snapshot differ |
| Unknown | Present | Historical presence is known; current policy is unresolved |

Freshness compares the relevant snapshot time with the configured target. Current-file comparison is metadataMatches, changed, or unknown. Known newer/different local observations cannot be counted as matching snapshot state. Exact current-content verification and restorability are separate and remain unverified unless an explicit future capability supplies that evidence.

Coverage results: meetsConfiguredEvidence, gap, unknown, notAssessed. The default requirement assesses ongoing protection, so a known current exclusion or outside-scope policy cannot be repaired by historical presence alone. The UI explains the actual evidence behind these labels rather than displaying an unconditional protected badge.

## Findings and action plans

Spotlight suggestions carry the observed unique-file count and a local identity reference. Separate schema-1 review receipts store exact raw path, object token, volume UUID, boot session, user choice and date. Matching receipts produce user-confirmed exclusion or a keep/dismiss choice; stale/missing receipts remain unknown. Verified policy is reserved and never emitted by this implementation. Backup eligibility, cleanup classification and manual search choices do not imply one another. Export DTOs omit the internal identity reference. See [decision 0013](decisions/0013-spotlight-suggestions.md).

| Entity | Essential information |
| --- | --- |
| Recommendation | Stable ID, category, evidence references, explanation, confidence, risk, estimated effect and exceptions |
| ActionPlan | ID/version, creation time, source generations, explicit targets, capture/recovery effects, operations, preconditions and review identity |
| PlannedOperation | Exact target/identity, predeclared same-volume staging destination, operation type, before/after intent, descendant effects, dependencies |
| ExecutionRecord | Plan/version, operation and phase, validation result, start/end, outcome, original/captured observations, error, post-state and recovery references |

Plan lifecycle: draft, readyForReview, reviewed, executing, completed, partiallyCompleted, cancelled, invalidated. Any material change to targets, policy, retained copies, or effects creates a new plan version requiring a new preview.

Operation outcomes: pending, validating, rejected, started, succeeded, failed, skipped, cancelled, outcomeUnknown. Journal state must allow recovery after a crash between an external mutation and its recorded completion.

Capture phases include capturePrepared, capturedUnverified, capturedVerified, heldNeedsReview and trashAppliedObserved. Persist intended capture location and expected identity before rename. Preserve the original token; a deliberate rename can change ctime, so establish a separate captured baseline only after full required identity/content/metadata/manifest checks. Missing final location can leave outcomeUnknown. A pre-persisted bookmark is a recovery hint requiring fresh validation, not authority or a guaranteed locator.

For policy operations, mutation acceptance and observed effective post-state are separate results. A successful request to remove a child's exclusion does not establish inclusion when an ancestor still excludes it.

## Provenance and exports

Derived evidence must retain source identifiers, rule/adapter versions, collection intervals, and completeness. Export envelopes must include schema version, app version, generation/evidence references, timestamps, redaction settings, and unresolved observations.

Secrets are referenced through opaque credential identifiers or selected file references; their values are not part of the persisted domain model or export schema.
