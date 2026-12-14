# macOS access probe

This experimental Swift probe exercises effective Time Machine exclusions, item-level changes on disposable fixtures, read-access counterexamples, configured destination discovery, and bounded history queries. It is independent of production targets.

Run from the repository root:

~~~sh
python3 spikes/sp001-macos-access/run.py
python3 spikes/sp001-macos-access/verify.py
~~~

The runner compiles with Swift 6 language mode and a macOS 27.0 target, creates an ad-hoc signed hardened-runtime app, and runs the same fixture through a linked command-line executable, direct packaged executable, and LaunchServices. Build artifacts and temporary roots are under the ignored .work directory. The default evidence output is evidence/observations.json; use --output to preserve a separate run. --skip-launch-services supports a headless environment but leaves that launch case untested.

The only mutations are native sticky-exclusion changes, rename, chmod, and removal inside newly created probe-owned fixtures. Existing fixture roots cause refusal rather than cleanup. The runner does not change Time Machine destinations, privacy settings, or user data, and it never uses sudo or registers a service.

History commands have a 10-second experimental bound and do not request mounting a backup. Destination output retains schema shape only; names, IDs, URLs and mount paths are discarded. History output retains timestamp-format/line-count summaries rather than actual backup dates. Other paths refer only to redacted fixtures. The sticky-xattr presence check is a diagnostic implementation detail, not a supported production origin API.

## Evidence

- evidence/observations.json is the current structured run with source hashes and signal/exit distinction.
- evidence/observations-initial.json preserves the first run, including observed history timeouts/FDA denial. Its redacted XML text is diagnostic and is not intended to be reparsed.
- evidence/observations-second.json preserves the second run, whose successful CLI/direct history output is summarized after collection with an explicit sanitization note.
- [Result record](../../docs/spikes/001-macos-access-results.md) explains conclusions and limits.

The semantic verifier checks observed counterexamples, including false/included answers for inaccessible paths, inherited Foundation values, and a successful child inclusion mutation that leaves effective exclusion active. A changed host policy can invalidate the ordinary fixture baseline; that failure must be investigated rather than bypassed.

## Manual continuation

The built app at .work/DirlumeAccessProbe.app is a concrete probe for further signed/privacy tests. Its bundle ID is org.dirlume.spike.access-probe. Do not rebuild/re-sign it between access-grant and relaunch observations.

On a controlled test Mac, a person can package/sign a stable Developer ID build and then repeat the same invocation while separately recording privacy grants, revocation, selected-root/container behavior and destination setup:

~~~sh
open -n -W spikes/sp001-macos-access/.work/DirlumeAccessProbe.app --args \
  --fixture "$PWD/spikes/sp001-macos-access/.work/manual-fixture" \
  --output "$PWD/spikes/sp001-macos-access/.work/manual-result.json" \
  --mode manual-controlled-access
~~~

The probe's output must be paired with the operator's recorded signing/access configuration; it does not discover a universal Full Disk Access entitlement. A passing ad-hoc run does not establish Developer ID/notarized behavior. See the continuation matrix in the result record before making the helper decision.
