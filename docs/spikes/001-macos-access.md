# SP-001 macOS access and Time Machine capabilities

Status: Inconclusive for Developer ID and helper validation; local exclusion semantics answered

Results: [macOS access and Time Machine investigation](001-macos-access-results.md)

Timebox: 2 to 3 engineering days, excluding controlled test setup

## Decision to make

Choose the access/distribution model and determine whether a narrowly scoped helper is necessary to satisfy the Time Machine audit on macOS 27.

## Questions

1. Which effective exclusion, destination, history and status fields are obtainable by a signed user application?
2. How do normal access, selected-root access, Full Disk Access, container prompts, revocation and relaunch affect those fields?
3. Can direct, inherited, path-based, volume and unresolved exclusions be distinguished without private APIs?
4. Which item changes work as the user, and how is remaining inherited exclusion reported?
5. If history/status requires root, can a supported helper expose only those queries with an acceptable access and deployment model?

## Working hypotheses

Native effective-exclusion queries and structured tmutil output can provide most audit evidence. Some history queries may require elevated access. Full Disk Access alone may not satisfy them. These are hypotheses to test in a signed app, not conclusions from running a terminal command.

## Experiments

Build a minimal signed probe with independent operations for effective exclusion, item metadata, destination discovery and documented status/history queries. Record API errors, process exit status, structured output, and timeouts separately.

Use a controlled matrix:

| Axis | Cases |
| --- | --- |
| OS | macOS 27.0 baseline and an available supported patch, recording exact builds |
| Identity | Development-signed probe and representative Developer ID packaging |
| Access | Ordinary user, selected root, Full Disk Access granted/denied/revoked, container access |
| Data | Accessible fixture, denied subtree, direct/inherited/path/volume exclusions |
| Destination | None configured, isolated local test destination, offline destination; network destination if available |
| Lifecycle | First run, relaunch, update/re-sign with the expected identity, access revocation |

Compare the app's observations with explicit reference tmutil queries under recorded privileges. Any root/helper experiment uses the same fixed query set, authenticates the caller, and cannot accept arbitrary executables. Do not introduce a production helper until necessity is established.

## Required evidence

- Per-operation capability matrix, including no-access and no-history cases.
- Captured command help/manual/API contracts for tested versions.
- Direct versus inherited-origin examples and unresolved cases.
- Signed-app permission/relaunch results rather than terminal-only observations.
- Helper necessity decision, candidate fixed interface and denial behavior if needed.
- Test configuration recovery notes and sanitized reproducible fixtures.

## Completion criteria

The spec names each promised Time Machine field, its supported interface, access prerequisite, failure state and fallback. The helper decision has supporting evidence. If a required field cannot be supported, record an explicit product/design choice rather than treating unknown as implementation completion.

## Specification updates

Update architecture.md, backup-auditing.md, the decisions index, R-TM-001/R-TM-002/R-ACT-004, AC-TM-001/AC-TM-002/AC-ACT-004, and the signed-app release checks.
