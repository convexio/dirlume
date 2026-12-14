# macOS access and Time Machine investigation results

Spike: [SP-001](001-macos-access.md)

Status: Inconclusive for the Developer ID and helper gate; effective-query semantics and bounded user-level fixture behavior answered

Date: 2026-10-27

## Outcome

Dirlume can use native effective-exclusion queries and user-level item changes for accessible fixtures in the observed environment. It must put access/existence checks around negative answers: both native/Foundation queries and a successful tmutil invocation reported false/included for an inaccessible child.

Foundation's exclusion resource value was also true for a child with only an ancestor exclusion. It cannot establish a child-owned exclusion. A successful child inclusion mutation did not override its excluded parent.

The helper decision remains open. In later runs, non-root CLI/direct execution obtained history timestamps, while the LaunchServices app received an explicit Full Disk Access denial. The installed manual's root requirement is not enough evidence to mandate a helper for every supported execution context.

## Reproducibility

The retained [probe and runner](../../spikes/sp001-macos-access/README.md) compile Swift in language mode 6 for arm64 macOS 27.0. They build an ad-hoc signed hardened-runtime application with bundle ID org.dirlume.spike.access-probe and exercise the same fixture as a linked CLI, a directly executed packaged binary, and a LaunchServices application.

Environment:

| Dimension | Observed |
| --- | --- |
| macOS | 27.0.1, build 26A434 |
| Architecture | arm64 |
| Xcode | 27.0, build 27A266a |
| Swift | 6.4, target arm64-apple-macosx27.0.0 |
| Effective user | Non-root |
| Packaged signature | Ad-hoc with hardened runtime; strict codesign verification passed |
| Developer ID Application identity | None available |
| Apple Development identity | None available |
| Full Disk Access state | Not globally established; no privacy settings inspected or changed |

Run:

~~~sh
python3 spikes/sp001-macos-access/run.py
python3 spikes/sp001-macos-access/verify.py
~~~

Current [structured observations](../../spikes/sp001-macos-access/evidence/observations.json) include source hashes. [Initial observations](../../spikes/sp001-macos-access/evidence/observations-initial.json) preserve the first history timeouts/denials; [second observations](../../spikes/sp001-macos-access/evidence/observations-second.json) preserve later successful CLI/direct history queries. The second record explicitly notes post-collection replacement of history values with shape/count summaries.

The fixtures were newly created under the probe's ignored work directory. Mutations affected only their sticky exclusions, permissions and names; cleanup removed them. No destination, privacy setting, personal data, fixed-path exclusion, volume exclusion, or privileged service was changed.

## Exclusion observations

The following outcomes repeated across all three launch modes:

| Fixture/operation | Native effective query | Fresh Foundation resource value | Independent observation |
| --- | --- | --- | --- |
| Accessible ordinary item | False | False | lstat and read-access checks succeeded |
| Direct sticky exclusion set through native API | True | True | Mutation returned OSStatus 0 |
| Child under sticky-excluded parent | True | True | Diagnostic child-local sticky xattr was absent |
| Clear child's item exclusion while parent remains excluded | Still true | Still true | Mutation returned OSStatus 0 |
| Clear parent exclusion | Child false | Child false | Mutation returned OSStatus 0 |
| Rename directly excluded file | True after rename | True after rename | Sticky exclusion followed the item |
| Clear renamed item's exclusion | False | False | Mutation returned OSStatus 0 |
| Nonexistent descendant | False | False | lstat/access failed with ENOENT |
| Child behind mode-000 parent | False | False | lstat/access failed with EACCES |

tmutil isexcluded -X returned exit 0 with IsExcluded equal to 0 for the inaccessible child. Its success status therefore does not replace a filesystem-access preflight.

The fixture's underlying sticky-xattr presence was inspected only as experimental evidence of the inherited case. That attribute name is an implementation detail, not a supported production origin interface. The production specification must not depend on it without a separate compatibility decision.

The native query's local SDK declaration has a Boolean return and an optional exclusion-type output, but no error result. The type output did not distinguish direct from inherited sticky exclusions in these fixtures. Fresh Foundation URL instances were used at each phase so the observed inheritance behavior was not inferred from a reused resource-value cache.

## Destination and history observations

Configured destination discovery succeeded without root in all three modes. Only its property-list schema shape was retained; destination names, identifiers, URLs and mount paths were discarded.

Observed shape:

~~~text
dictionary
  Destinations: array
    dictionary
      ID: string
      Kind: string
      LastDestination: numberOrBoolean
      Name: string
      URL: string
~~~

This is one configured-host shape. It does not validate unconfigured, mounted/offline, local/network, or multiple-destination cases.

| Query context | First run | Second run | Current third run |
| --- | --- | --- | --- |
| CLI latestbackup/listbackups with timestamp option | Both reached the explicit 10-second timeout | Both exited 0 and produced timestamp-only output | Both exited 0 with timestamp-only output |
| Direct packaged executable | Both reached the timeout | Both exited 0 and produced timestamp-only output | Both reached the timeout again |
| LaunchServices ad-hoc application | Both returned exit 80 with Full Disk Access-required diagnostics | Same denial class repeated | Same denial class repeated |

Actual backup dates are not retained. Successful history observations establish that these commands can work as a non-root user in the CLI/direct context on this machine. They do not establish which responsible process supplied access, that the app itself has Full Disk Access, or that a stable Developer ID application behaves identically.

Timeouts were recorded as timeouts, not permission denial. The repeated direct-execution variability has no established cause in this experiment. Child termination by signal is recorded separately from a natural process exit in the current harness. No backup-mount request was passed.

The current semantic verifier passed 82 checks across the three launch modes, including the inaccessible-path, inherited-value, remaining-parent-exclusion and redaction counterexamples.

## Reference contracts

The local macOS SDK BackupCore.h declaration was inspected for the native query/mutation signatures. Apple's public [effective exclusion query](https://developer.apple.com/documentation/coreservices/1443602-csbackupisitemexcluded) and [item exclusion mutation](https://developer.apple.com/documentation/coreservices/1445043-csbackupsetitemexcluded) are the candidate interfaces. Their observed behavior is established by the retained fixture evidence above.

The installed tmutil(8) manual documents history-query privilege requirements, but the observed successful non-root contexts prevent treating that text as a universal runtime rule. The runtime help includes destinationinfo, isexcluded and timestamp variants of latestbackup/listbackups. An undocumented running-backup status command was not used as a production-interface assumption.

## Design consequences

1. A false native/Foundation result or IsExcluded equal to 0 is insufficient to label an inaccessible or nonexistent path eligible. Record the query's reported value, access/existence observation, and resulting unknown reason separately.
2. A readable excluded ancestor can be independent evidence of inherited exclusion, but an effective child value does not prove whether that child also owns an exclusion. Preserve unresolved origin.
3. An OSStatus 0 mutation is an operation result. Re-read effective policy and show remaining inherited exclusion before claiming inclusion.
4. Status queries need cancellation, a time budget, explicit timeout/failure/denial states, and provenance identifying the tested application/signing context.
5. Keep the core unprivileged. Do not mandate or implement a root helper based only on the manual's wording. Decide after a stable Developer ID app with deliberately controlled Full Disk Access and an isolated destination is tested.

The decision is recorded in [Time Machine evidence and access boundaries](../decisions/0002-macos-access.md). These consequences inform R-TM-001, R-TM-002 and R-ACT-004, the policy observation model, and AC-TM-001/AC-TM-002/AC-ACT-004.

## Remaining continuation matrix

| Missing case | Concrete next observation | Decision it resolves |
| --- | --- | --- |
| Stable Developer ID/notarized identity | Sign the retained app with the intended identity; run through LaunchServices | Distribution-context parity |
| Deliberately granted Full Disk Access | Person grants access to that stable probe, then relaunches without rebuilding/re-signing | Whether user-level history queries suffice |
| Revocation and update identity | Revoke access; relaunch; repeat an update preserving intended signing requirements | Permission lifecycle and stale-capability invalidation |
| Selected-root/container access | Add a controlled file-selection/container fixture and record prompts/denials | Bookmark/container access design |
| Isolated backup destination | Configure a test destination on a controlled test Mac and exercise available/offline/no-history states | Reliable history and destination-state classification |
| Fixed-path/volume exclusion origin | Use an isolated test setup with recorded configuration restoration | Origin fidelity and broader policy proposals |
| Helper, only if needed | Compare the same fixed read-only queries under supported service management after the FDA-granted test | Necessary privileged interface and denial behavior |
| Baseline 27.0 and another patch | Repeat the capability corpus under recorded builds | Compatibility declaration |

No root-helper experiment is justified until the FDA-granted packaged-app test distinguishes an actual privilege requirement from launch/privacy context. If that test still cannot provide required history, the helper design needs authenticated fixed queries and a separate controlled validation.

## Completion

The local user-level exclusion contract has concrete evidence and a reproducible harness. The overall access/helper gate remains inconclusive because a Developer ID identity, controlled Full Disk Access state, isolated destination, and full OS/access matrix were not available in this run.

This result supports specification hardening now; it does not satisfy the signed-app release gate or establish that every Time Machine requirement is implemented.
