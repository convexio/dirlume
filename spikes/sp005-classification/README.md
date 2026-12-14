# Contextual classification probe

This experimental declarative evaluator recognizes proposed artifact/cache roles using newly generated fixtures. It never runs project configuration, package managers, application code, or user scripts.

Run from the repository root with Python 3.11 or later:

~~~sh
python3 spikes/sp005-classification/run.py
python3 spikes/sp005-classification/verify.py
python3 spikes/sp005-classification/real_layouts.py
python3 spikes/sp005-classification/verify-real-layouts.py
~~~

The runner writes evidence/observations.json and removes its disposable .work fixtures. Use --output with another directory to preserve a separate repeat. A real stdlib venv is generated with --without-pip; everything else is synthetic.

The real-layout runner separately uses available installed Cargo/Swift/Go/Node/npm/pnpm/Ruff/Gradle/Maven tools on dependency-free authored projects. Temporary roots stay outside user-home ancestry, with explicit per-tool cache/configuration controls; HOME is not overridden. It performs offline builds/installations with lifecycle scripts disabled and removes the fixtures. It writes evidence/real-layouts.json, preserving both matches and predicate failures. Maven's unavailable offline plugin and Yarn's unconfigured shim are expected evidence, not reasons to download a toolchain.

The artifact oracle evaluates only probe-authored manifests/build code; the classifier never evaluates project code. The npm postinstall sentinel specifically checks lifecycle-script suppression.

## Retained artifacts

| File | Purpose |
| --- | --- |
| rules.json | 37 versioned experimental rules |
| rules.schema.json | Initial declarative schema; full-schema engine not tested |
| application-inventory.json | Named applications, state boundaries and version gaps |
| sources.json | Primary documentation URLs and observed research versions |
| evaluator.py | Bounded metadata/manifest evaluator with no code execution |
| run.py | Fixture generation, expected counterexamples and observations |
| verify.py | Retained evidence, coverage, source/input hashes and privacy checks |
| evidence/observations.json | 162 checks over 153 cases and their limits |
| real_layouts.py | Installed-tool artifact generation with isolated configuration/cache |
| verify-real-layouts.py | Actual layout, failed-predicate, isolation and source binding checks |
| evidence/real-layouts.json | 13 actual observations: 7 recognized, 5 predicate misses, 1 unavailable artifact |

The corpus covers every required ecosystem, ownerless/malformed/oversized/nested contexts, custom paths, symlinks, state and editable/local artifacts, missing regeneration/version/modification evidence, and inert configuration code. Recognition and unsafe-action false positives are reported separately.

## Interpretation

The high/medium confidence labels describe the fixture's owner/type evidence. Regeneration evidence and action risk are independent. A cleanup candidate still requires a reviewed action plan; the probe performs no cleanup or backup changes.

Version, modification and regeneration receipts are explicit synthetic inputs simulating an upstream resolver. They are not facts inferred from directory names. The fixtures establish neither real application version support nor the trustworthiness of production receipts.

Application candidates always require manual review. Safari has no implemented rule. A full JSON Schema validator was unavailable; the runtime uses a narrower allowlist validator. No personal application/cache/project content was read.

See the [result record](../../docs/spikes/005-classification-results.md) for primary-source findings and remaining production gates.
