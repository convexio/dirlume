# SP-005 contextual rule validity

Status: Inconclusive for real-version and application inventory conformance; bounded rule/evidence contracts resolved

Date selected: 2026-10-27

## Decision to make

Define contextual ownership, versioned structural predicates, regeneration/modification evidence, and an initial ecosystem/application inventory that can produce explained recommendations without interpreting names as disposability.

## Questions and experiments

1. Can a bounded declarative evaluator distinguish every required ecosystem's artifact names from unrelated directories?
2. Do nested projects, malformed/oversized manifests, custom locations and links retain honest context boundaries?
3. Can strong owner recognition coexist with manual-review action risk?
4. Which documented cache roots contain offline inputs, local history, credentials or other retained state?
5. What evidence remains missing before the proposed rules declare real-version support?

The retained prototype evaluates newly generated fixtures only. It reads bounded JSON/TOML/XML/INI/Python/Swift metadata without executing project scripts or manifests. Explicit fixture receipts simulate the upstream resolver's version, regeneration, modification and location observations; they are not discovered from untrusted project files.

## Required outputs

- Versioned rule data and schema, reproducible corpus, evaluator and verifier.
- Every required ecosystem plus named application-cache candidates.
- Separate recognition false positives, missed candidates and unsafe-action false positives.
- Source/version boundaries and remaining real-layout verification.
- Specific amendments to classification, recommendations and acceptance examples.

## Result

[SP-005 result record](005-classification-results.md)

The local corpus resolves rule-context and action-risk contracts. It does not close real application/tool version conformance, complete cache-location discovery or proof of regeneration availability.
