# Time Machine evidence and access boundaries

Status: Accepted for query interpretation and user-level mutation boundaries

Date: 2026-10-27

Evidence: [SP-001 results](../spikes/001-macos-access-results.md)

## Context

The native effective-exclusion query has no error channel. On macOS 27.0.1, native and Foundation queries returned false for inaccessible/nonexistent fixtures, and tmutil isexcluded returned success with an included result for an inaccessible child.

Foundation's resource property included ancestor exclusion. Clearing a child's item exclusion returned success while effective exclusion remained active. History queries differed between CLI/direct and LaunchServices contexts.

## Decision

- Keep query result, access/existence state, effective policy, and origin confidence as distinct evidence.
- Interpret negative exclusion answers as unknown when the required path/access observations fail. A successful command exit alone cannot establish eligibility.
- Do not interpret a Foundation exclusion value as proof that an exclusion is directly attached to the item.
- Treat successful item mutation and effective post-policy as distinct results. Re-read effective policy before describing the user-visible outcome.
- Bound subprocess queries and preserve timeout, natural exit, signal, denial and incomplete-output distinctions.
- Keep analysis and item changes in the logged-in user context.

## Unresolved helper decision

SP-001 did not establish that root is necessary. Later non-root CLI/direct history queries succeeded, but a LaunchServices ad-hoc app received Full Disk Access-required errors. No production Developer ID identity or controlled granted-FDA packaged-app test was available.

The helper decision stays open until that specific test and an isolated destination establish a need. A helper, if required, must expose authenticated fixed read-only queries rather than arbitrary process execution.

## Consequences

Inaccessible scopes cannot acquire an eligible policy label from a false Boolean. Exclusion-origin explanations can remain unresolved even when effective exclusion is known. Policy-change previews/results must show inherited effects.

Developer ID, permission lifecycle, destination variants and supported-OS compatibility remain release validation work. Terminal or ad-hoc probe success is not substituted for those checks.
