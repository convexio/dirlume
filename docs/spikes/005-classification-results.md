# Contextual classification investigation results

Spike: [SP-005](005-classification.md)

Status: Inconclusive for the full production corpus; bounded context and recommendation contracts resolved

Date: 2026-10-27

## Outcome

The declarative prototype passes **162 checks across 153 classification cases**, covering **37 rules** and every required ecosystem family. Its synthetic corpus produced zero recognition false positives, zero missed candidates and zero unsafe-action false positives. Thirty-seven counterexamples retained an artifact basename/structure but removed owner evidence; all remained unrecognized.

These are corpus results, not a measured production accuracy rate. A separate installed-tool experiment generated actual dependency-free artifacts: 7 of 13 observations matched the synthetic predicates, 5 exposed real predicate misses, and Maven could not generate its artifact offline. No personal project, cache, installed application data, or real credential was inspected.

The strongest source findings concern retained state: Yarn project caches may be committed offline inputs; Cargo home includes credentials and installed executables; JetBrains system/cache directories include Local History; and custom Chromium profiles can colocate cache with profile state. Recognizing an owner does not authorize deleting its root.

## Reproducibility and evidence

Run from the repository root:

~~~sh
python3 spikes/sp005-classification/run.py
python3 spikes/sp005-classification/verify.py
python3 spikes/sp005-classification/real_layouts.py
python3 spikes/sp005-classification/verify-real-layouts.py
~~~

Use --output on the runner to preserve a separate repeat. It creates new fixtures under the ignored .work directory and removes them before exit.

- [Harness and limits](../../spikes/sp005-classification/README.md)
- [Structured observations](../../spikes/sp005-classification/evidence/observations.json)
- [Installed-tool layout observations](../../spikes/sp005-classification/evidence/real-layouts.json)
- [Rule pack](../../spikes/sp005-classification/rules.json)
- [Rule schema](../../spikes/sp005-classification/rules.schema.json)
- [Named application inventory](../../spikes/sp005-classification/application-inventory.json)
- [Primary reference inventory](../../spikes/sp005-classification/sources.json)

Evidence records Python/platform identity, collection time, exact source/input hashes, each expected/actual result, and its supporting/review reasons. Fixture names are relative and synthetic. No network is required to rerun the corpus.

## Actual installed-tool artifacts

The continuation used newly authored projects in a disposable temporary root outside user-home ancestry. Each tool received explicit cache/configuration locations or isolation flags; HOME was not overridden. Builds were dependency-free/offline, npm scripts were disabled, and no existing repository/cache was reused. Child process groups have bounded timeouts. Temporary artifacts were removed.

| Producer | Measured version | Actual result against the experimental predicate |
| --- | --- | --- |
| Cargo/rustc | 1.99.0 | target and its owner metadata recognized |
| SwiftPM/Swift | 6.4 | .build recognized; internal symlinks still force review |
| Go | 1.27.1 | Explicit build cache recognized; bounded inspection reached its limit and preserved review |
| Node/npm | 26.11.1 / 11.20.0 | Local dependency installation recognized; postinstall sentinel did not run |
| npm cache | 11.20.0 | Cache existed, but its hash-bucket paths did not match the synthetic literal entry predicate |
| pnpm dependencies | 12.11.2 | Valid .pnpm/lock.yaml was present, but another alternative marker crossed a normal dependency symlink; the v1 evaluator rejected the owner observation |
| pnpm store | 12.11.2 | Actual configured store uses a v11 subdirectory and hashed buckets; the literal unversioned fixture predicate missed it |
| Python venv | 3.12.9 | Generated pyvenv.cfg recognized; symlink/regeneration uncertainty kept review |
| Python bytecode | 3.12.9 | Actual sample.cpython-312.pyc did not match the synthetic 315 filename |
| Ruff | 0.17.0 | Explicit isolated cache recognized |
| Gradle | 9.8.1 | Project cache recognized; actual classes/java/main/Example.class missed the synthetic classes/Main.class predicate |
| Maven | 3.9.16 | Offline compilation failed because maven-resources-plugin was unavailable in the fresh isolated repository; no target artifact was produced |
| Yarn | Unconfigured mise shim | Version query failed with no configured shim version; no download, install or cache claim followed |

There are **five recognition misses among existing real artifacts**, reported explicitly rather than folded into the synthetic zero-miss metric. Maven's absent artifact is an unavailable generation case, not a classifier miss. Yarn did not produce an artifact and is outside that denominator. npm and pnpm lifecycle-script sentinels remained absent.

This changes the schema direction: production structural predicates need bounded, typed, version-aware signature/entry matching rather than literal example filenames. The current 37-rule data is an experimental inventory, not a release pack. Real-tool matches still produce review-only results because recognizing layout does not establish modification or regeneration receipts.

pytest, mypy, .NET and several other ecosystem executables were unavailable or not executed. No broad toolchains or application profiles were downloaded to conceal those gaps.

## Production predicate changes required by the misses

Keep the failed literal examples in the regression corpus. The following are proposed native contracts, not predicates claimed to have passed this experiment:

| Candidate | Narrow context-relative predicate | Version and negative controls |
| --- | --- | --- |
| Python bytecode | A __pycache__ below the nearest established Python/source context; bounded filename parsing for producer cache tag/optimization suffix, paired with bytecode magic/header and adjacent source/producer evidence | Pin supported tag/magic pairs. Reject text renamed to .pyc, mismatched tags/magic, unsupported formats, symlinked entries and an unrelated __pycache__. Unknown format remains review-only. |
| Gradle class output | A bound Gradle build directory's classes/language/source-set subtree, with source-set/language provenance and bounded class-file signature checks | Do not hard-code Main.class or flatten classes/java/main. Reject wrong class magic and unbound source sets/custom paths; mixed user/deployment output stays review-only. Do not evaluate Gradle code to discover locations. |
| npm download cache | Explicit configured _cacache role with pinned index/content layout evidence, bounded index-record parsing and content/integrity association | Do not hard-code an example bucket/entry name. Reject arbitrary directories that only copy index-v5/content-v2 names, malformed/oversized records, unresolved versions, links and entire npm homes containing other state. npm documentation warns that internals are not a stable interface. |
| pnpm dependency container | Bounded producer metadata in .modules.yaml and .pnpm/lock.yaml can establish the container independently from linked package entries | Three-valued alternative predicates must preserve a successful owner signature while recording a linked/unreadable alternative as action risk. Never follow a dependency alias to establish deletion scope; symlinked candidate roots still fail. |
| pnpm download store | Explicit store binding plus pinned store-version/layout and typed hash-bucket evidence | Do not assume unversioned files/ab/content. Unknown store formats, per-filesystem relocation, modified content and non-store neighbors require review; verify v11 under the measured pnpm12.11.2 before declaring that combination. |

The native predicate vocabulary should separate context-relative selectors, typed directory/file signatures, version constraints and inspection budgets. Each predicate needs explicit maximum entries, depth, bytes and parse complexity, plus unknown/unsupported outcomes. A glob match is a locator, not structural proof.

Owner/version/location provenance must come from scanner/resolver observations outside untrusted project assertions. Validating a known cache format still does not establish that every package can be downloaded again, that sources remain available, or that local modifications are absent.

## Measured behavior

| Case family | Observation |
| --- | --- |
| Required ecosystem positives | All 37 proposed layouts were recognized under explicit fixture context/structure |
| Names without owner context | All 37 remained unrecognized |
| Missing cache structure | All 37 remained unrecognized |
| Malformed manifests | JSON/TOML/XML/Gradle/Swift marker counterexamples did not establish ownership |
| Nested project boundaries | A child project did not inherit an unrelated parent's ecosystem or framework dependency |
| Manifest/tree limits | Oversized manifests were rejected; incomplete bounded tree inspection forced review |
| Custom locations | An explicit candidate/owner binding was required; a similar unbound path did not qualify |
| Symlinks | Candidate/ancestor links were rejected; a descendant link forced review without traversal |
| Local/retained state | Known modifications, LocalHistory, cookies, editable installs, credentials and local publications forced review |
| Regeneration | Missing version/modification/regeneration receipts and unavailable download inputs forced review |
| Strong ownership with risk | Known owner confidence stayed high while modification/offline/protection risks independently required review |
| Inert project code | A nox file containing a sentinel write was parsed but never executed |
| Real stdlib venv | A newly created venv with pyvenv.cfg was recognized and retained for review |
| Rule pack integrity | Unknown executable fields, scope escapes and excessive read bounds were rejected |

The 256-entry tree and 64-KiB manifest limits are experimental bounds, not accepted whole-product performance limits. Reaching a bound preserves an unresolved/review state rather than proving clean contents.

## Initial ecosystem corpus

| Family | Candidate coverage | Recommendation boundary |
| --- | --- | --- |
| JavaScript/TypeScript | node_modules, Next.js cache, Turborepo cache, Vite cache, npm/pnpm/Yarn downloads | Framework dependency/context required; dependency stores and offline/local patches remain review-only |
| Rust | target, target/tmp, Cargo registry downloads and git database | Cargo context or explicit cache binding; retain local/unpublished/offline content |
| Python | .venv/venv, bytecode, pytest/mypy/ruff, tox/nox, pip/Poetry download caches | pyvenv.cfg/config context and source/regeneration evidence; editable/stateful environments require review |
| Swift/Xcode | SwiftPM .build, DerivedData intermediates and index candidates | Do not execute Package.swift or delete all DerivedData; retain symbols/archives/diagnostics |
| Go | Build cache and module download cache | Configured locations need explicit binding; module/source modification risk stays visible |
| Gradle | Build output, project cache and global dependency cache | Configurable paths; whole project/global cache roots remain review-only |
| Maven | target and local repository candidates | Local repository can contain locally installed/unpublished artifacts and remains review-only |
| .NET | obj and bin with project context | Parse project metadata without MSBuild evaluation; deployment/stateful output needs review |

Exact rule predicates are intentionally a small synthetic layout vocabulary, not a complete real-tool directory parser. The data format demonstrates versioning, owner markers, selectors, bounded structural evidence, category, regeneration, references and forced-review policy.

## Named application inventory

| Application | Proposed boundary | Verification status |
| --- | --- | --- |
| Apple Xcode | Explicit DerivedData project index/intermediate subtrees | Synthetic structure; actual Xcode layout/version capture still required |
| Google Chrome | Bound profile cache subtree, separately from profile state | Chromium root mapping documented; actual binary/cache version unverified |
| Chromium | Same separation using its own owner identity | Synthetic structure; release/channel variants unverified |
| IntelliJ IDEA | Bound caches subtree within the configured system directory | 2026.2 docs reviewed; Local History and other system data excluded from cleanup scope |
| Apple Safari | Inventory candidate only; no hard-coded actionable rule | Safari 27 layout and container/shared ownership unverified |

All implemented application rules require manual review, even under fixture-attested ownership. Safari is not counted among the 37 implemented rules. R-CLASS-003 remains a release obligation; naming an application or passing a synthetic cache fixture does not fulfill its real-version behavior.

## Primary source findings

- [Yarn cache strategies](https://yarnpkg.com/features/caching) documents project-local offline/zero-install caches. Reacquisition cannot be presumed merely because a directory is named cache.
- [Cargo home](https://doc.rust-lang.org/beta/cargo/guide/cargo-home.html) documents an unstable layout alongside credentials and installed binaries. Target specific cache roles, not the entire home.
- [pip caching](https://pip.pypa.io/en/stable/topics/caching/) identifies cache layout as an implementation detail and documents the macOS XDG change in 26.2. Location rules need version/configuration evidence.
- [Poetry configuration](https://python-poetry.org/docs/configuration/#cache-dir) separates macOS cache and application-data roots; the latter is not disposable.
- [Turborepo caching](https://turborepo.dev/docs/crafting-your-repository/caching) identifies .turbo/cache and configurable/shared-worktree locations. The prototype scopes its cache candidate below the .turbo container.
- [Chromium directory mapping](https://chromium.googlesource.com/chromium/src.git/+/HEAD/docs/user_data_dir.md) allows cache/profile colocation under custom locations; reject whole-profile cleanup.
- [IntelliJ directories](https://www.jetbrains.com/help/idea/directories-used-by-the-ide-to-store-settings-caches-plugins-and-logs.html) places Local History with caches in its system directory. [Cache invalidation](https://www.jetbrains.com/help/idea/invalidate-caches.html) treats Local History and cookies as distinct consequences.

Other primary references and their observed documentation versions are in sources.json. Documentation versions describe research provenance, not actual binary conformance. Local xcodebuild help also confirms that DerivedData has an explicit configurable path; it does not verify the synthetic subtree layout.

## Design consequences

1. Keep owner/type confidence, regeneration confidence, modification evidence and action risk as separate values.
2. A nearest nested project is a boundary even when its manifest is malformed or belongs to another ecosystem. Do not borrow an ancestor's successful context.
3. Global/tool/application paths need trusted external location/owner provenance. A project-supplied file claiming ownership is not that provenance.
4. Recognized structure is a candidate classification. Missing, stale or incomplete version/modification/regeneration evidence forces review.
5. Keep rule packs declarative, versioned, bounded and schema-validated; reject unknown predicates/fields rather than evaluating code.
6. Scope actions to verified cache subtrees. Whole package-manager homes, application profiles and IDE system directories mix retained state with cache.
7. Deduplicate multiple rule findings by entry identity before calculating recommendation effects; Xcode developer/application rules can describe the same data.

## Remaining gates and smallest continuation

| Gap | Next experiment |
| --- | --- |
| Real versioned layouts | Replace the five measured predicate misses with bounded typed/versioned signatures and alternative-evidence semantics; expand actual layout capture to the remaining tools/frameworks |
| Application versions | Use controlled fresh app profiles to capture Chrome/Chromium/IntelliJ/Xcode cache and retained-state fixtures; separately investigate Safari 27 |
| Configuration discovery | Implement bounded parsers and precedence rules for explicit custom/cache locations, unresolved variables and worktrees; never run project configuration |
| Modification/regeneration receipts | Define who can establish each receipt, its freshness/identity binding and what unknown means; synthetic facts are not detection |
| Complete predicate schema/runtime | Port the bounded evaluator to native Swift, validate against the schema, and test unsupported versions/predicates/inspection limits |
| Production error/scale behavior | Integrate scanner completeness, providers/permissions and large-corpus costs without silently promoting partial inspection |

The retained JSON Schema is an initial artifact. The executable prototype uses its own bounded allowlist validator; a full JSON Schema implementation was not installed or tested in this run.

The [classification decision](../decisions/0006-classification-rules.md) adopts the conservative evidence boundaries and retains the actual production corpus as a named gate. Proposed shared-spec amendments cover R-CLASS-001 through R-CLASS-004, R-REC-001, AC-CLASS-001 through AC-CLASS-003, and recommendation overlap handling.
