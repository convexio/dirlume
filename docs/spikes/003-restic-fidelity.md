# SP-003 restic policy and snapshot fidelity

Status: Inconclusive for full charter; bounded local findings resolved

Results: [Restic fidelity results](003-restic-fidelity-results.md)

Timebox: 2 to 3 engineering days

## Decision to make

Choose initial import formats, supported restic versions/backends, policy-evaluator strategy, snapshot selection/mapping, and exclusion export encoding.

## Questions

1. Which real definition shapes are needed first: plain invocations, source lists, resticprofile, autorestic, or a normalized form?
2. Can a Swift evaluator match supported restic policy semantics, or is a constrained helper warranted?
3. What evidence establishes relevant snapshot presence/absence when jobs share repositories or paths move?
4. How should partial backups, unknown options, unresolved environments and backend commands affect confidence?
5. Can literal exclusion targets be exported without changing their intended scope?

## Experiments

Start with sanitized representative definitions and a declared restic version baseline. Pin the reference version and preserve its help output, upstream behavior/tests and relevant JSON samples.

Use isolated local repositories and a fixture corpus covering:

- Source roots, explicit file sources, relative roots and source-list formats.
- Pattern ordering, negation, recursive matching, case variants and excluded ancestors.
- Environment-dependent policy, cache tags, marker files, file-size limits and filesystem boundaries.
- Cloud-file options where supported, unknown flags and unresolved inputs.
- Spaces, pattern characters, Unicode, dollar signs and line breaks in literal export targets.
- Multiple hosts/tags/root sets, old snapshots, path remapping and incomplete/failed listings.

Compare a small evaluator prototype with actual reference snapshot contents. Backups used as the oracle are test-harness operations against disposable repositories; they are not part of Dirlume's runtime command surface.

Prototype restricted command tokenization and normalized JSON import. Show that dynamic shell syntax, hooks, password commands and untrusted executable overrides remain inert. Investigate transport/backends separately from the local repository oracle.

Prototype streamed snapshot listing and join rules. Compare policy eligibility, historical presence, metadata differences and unknown states explicitly.

## Required evidence

- Version/backend/import compatibility table and unresolved real-workflow requirements.
- Parity corpus with matched included/excluded sets and explained discrepancies.
- Evaluator-versus-helper decision with operational/maintenance consequences.
- JSON examples, failure/truncation handling and explicit mapping/selection rules.
- Literal exclusion round-trip results and unrepresentable cases.
- Updated definitions of eligible, absent, snapshot-confirmed and metadata comparison.

## Completion criteria

The supported initial contract is bounded and reproducible. All declared policy cases agree with the reference tool; unsupported inputs produce specific unknown reasons. Snapshot absence requires complete relevant evidence. Exports reproduce previewed policy effects or reject the target.

If the timebox cannot cover the proposed option surface, record a precise compatibility boundary and the next necessary experiment. Do not silently ignore semantics to pass parity.

## Specification updates

Update backup-auditing.md, domain-model.md, architecture.md, actions-and-safety.md, R-RESTIC-001 through R-COV-003, R-EXPORT-003, AC-RESTIC-001 through AC-COV-002, AC-EXPORT-002, and compatibility decisions.
