# Restic matcher conformance continuation results

Status: Answered for the bounded software comparison; production conformance failed

Date: 2026-10-27

Related investigation: [SP-003](003-restic-fidelity-results.md)

## Conclusion

The broader corpus invalidates any assumption that passing the earlier 142 examples establishes native restic matcher compatibility. Across 788 bounded cases, the frozen Swift functions and explicit validation/case adapters produced **98 semantic mismatches** and **seven process-budget inconclusives** against the official pinned Go filter package.

All 142 earlier examples still agree. No earlier source or evidence was modified, and no matching behavior was repaired during this continuation.

The native direction remains possible, but the regex-based prototype must not become a production policy evaluator without replacing or precisely reproducing Go-compatible syntax, error handling, Unicode casing and bounded execution.

## Reproducibility and scope

| Item | Recorded value |
| --- | --- |
| Official source | restic v0.19.1 commit 6aa3a516ce654808a1f28f9fa21e9b7c8e6e90bf |
| Go oracle | Direct calls into that source's internal/filter package |
| Oracle runtime | Go 1.27.1, Unicode 17.0.0 |
| Native toolchain | Swift 6.4, arm64 macOS 27 target |
| Host | macOS 27.0.1 build 26A434, arm64 |
| Generated seed | 20261027 |
| Comparison duration | 22.748 seconds |
| Repository/backend access | None; inputs are synthetic strings |

The official source was compiled with the available Go toolchain. This measures pinned restic code with Go 1.27.1, rather than claiming that every dependency/runtime detail equals the installed restic binary built with Go 1.26.5.

The [runner README](../../spikes/restic-conformance-continuation/README.md) gives reproduction commands. Retained [source references](../../spikes/restic-conformance-continuation/source-reference.json), [corpus](../../spikes/restic-conformance-continuation/cases.json), [results](../../spikes/restic-conformance-continuation/evidence/results.json), and [source/artifact manifest](../../spikes/restic-conformance-continuation/evidence/manifest.json) provide the exact boundary.

## Measured results

| Group | Cases | Equal | Mismatches | Budget inconclusive |
| --- | --- | --- | --- | --- |
| Prior static examples | 142 | 142 | 0 | 0 |
| Pattern validation adapter | 30 | 20 | 10 | 0 |
| Pattern-edge matching | 90 | 62 | 28 | 0 |
| Empty-path child queries | 30 | 0 | 30 | 0 |
| Pattern-edge ordered lists | 30 | 16 | 14 | 0 |
| Raw Unicode matching | 28 | 28 | 0 | 0 |
| Case-conversion adapters | 70 | 62 | 8 | 0 |
| Deterministic generated cases | 360 | 352 | 8 | 0 |
| Bounded complexity | 8 | 1 | 0 | 7 |
| Total | 788 | 683 | 98 | 7 |

Errors compare by error-versus-value semantics, not the spelling of diagnostic messages. Of the 98 mismatches, 80 occur in unchanged matching functions; 10 involve the added validation adapter and eight involve added case-conversion adapters.

The corpus deliberately includes invalid and unsupported inputs to compare error contracts; not every disagreement represents a valid production policy. The valid-pattern value counterexamples below establish incompatibility independently of those error tests.

## Counterexamples

| Case | Official Go behavior | Frozen Swift or explicit adapter |
| --- | --- | --- |
| Validate [a-] | Invalid pattern | NSRegularExpression accepts it |
| Validate [z-a] | Valid pattern | NSRegularExpression rejects it |
| Match [[:alpha:]] against /fixture/a | False | True |
| Child match with a nonempty pattern and empty path | Error | True |
| Match /**/a?/** against /a/newline/ab, with an actual LF component | False | True |
| Case-insensitive match of i against U+0130 | True | False with Swift lowercased() |
| Lowercase U+0130 | One scalar i | i followed by combining dot |

The LF example is recorded exactly in deterministic-generated-0771; the table's word newline describes that literal path component.

The validation differences show that accepting ICU regex syntax is not equivalent to Go filepath.Match validation. The matching differences also include ordinary value-versus-value disagreements, so merely normalizing errors would not establish equivalence.

The casing adapters are explicitly experimental additions. They demonstrate that a straightforward Swift lowercased() implementation would not reproduce Go strings.ToLower for the measured characters. They do not claim that the earlier probe already implemented case-insensitive exclusions.

## Complexity and failure handling

Each ordinary engine invocation had a 0.5-second timeout, and each of the eight complexity invocations had a 0.25-second timeout. A 120-second overall comparison budget, two/three-second soft/hard CPU limits, disabled core dumps, and bounded inputs/retained outputs constrained execution.

Seven Swift invocations exceeded the complexity timeout. Two corresponding Go invocations also timed out. The remaining five Swift timeouts had completed Go results within the budget. These are budget observations, not proof that an engine would never terminate. No panic or process crash was observed, and no case was skipped by the overall deadline.

Repeated recursive wildcards and repeated component wildcards are enough to require a production work budget. Delegating to the upstream Go matcher alone would not remove the need for cancellation and bounded evaluation.

## Design implications

1. Keep pattern syntax validation separate from matching and faithful to the selected restic semantics version.
2. Reject empty/invalid paths with defined error states instead of allowing them to become eligible/included decisions.
3. Preserve Go-compatible scalar casing for insensitive patterns; record the Unicode/runtime compatibility boundary.
4. Replace the naive regex translation or prove each syntax translation against the oracle, including the retained value counterexamples.
5. Apply work/cancellation budgets and report evaluation unknown when they are exhausted.
6. Preserve the old 142-case result as a narrow feasibility observation. Full native production conformance remains open.

The next implementation step is a deliberate matcher design decision using these counterexamples, not a larger uncontrolled fuzz run. Traversal/options integration, real cloud/filesystem boundaries, transport profiles and version expansion remain the separate SP-003 gates.

The authoritative reference is the [pinned restic filter implementation](https://github.com/restic/restic/blob/6aa3a516ce654808a1f28f9fa21e9b7c8e6e90bf/internal/filter/filter.go), with [its validation examples](https://github.com/restic/restic/blob/6aa3a516ce654808a1f28f9fa21e9b7c8e6e90bf/internal/filter/filter_patterns_test.go). The retained wrapper calls that package directly.
