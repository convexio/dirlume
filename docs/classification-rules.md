# Contextual artifact and cache classification

Dirlume identifies the owning ecosystem or application before interpreting artifact names. All ecosystem families below are required for 1.0.

## Rule evaluation

Evaluation has three stages:

1. Discover bounded project/application context and its supporting evidence.
2. Evaluate artifact structure, ownership, exceptions, and regeneration conditions.
3. Produce classification evidence and permitted recommendation types.

A directory called target, cache, venv, bin, or obj is not sufficient evidence. The nearest project boundary applies even if its manifest is malformed or belongs to another ecosystem; do not borrow a more distant successful context. A global tool cache uses trusted tool-specific location/structure evidence rather than requiring a project manifest beside it.

Rules are declarative data. They must not execute arbitrary code, shell commands, package-manager hooks, or project-provided scripts. Initial rule packs are bundled and versioned with the app.

## Rule pack schema (version 2)

The bundled pack is `Sources/Classification/Resources/rules.json`. Rule-specific behavior lives in the pack; Swift code is generic over these fields. Format checks that need real code are a small closed set of named validators: a rule names one, and an unknown name fails decoding at load (covered by `RulePackTests`). `pack_version` is part of the classification analysis key, so any rule change bumps it and stale rows are never reused.

| Field | Meaning |
| --- | --- |
| `schema_version`, `pack_version` | Pack format (2) and content version (1.4.0) |
| `project_markers[]` | `name` (literal or glob), `boundary` (establishes the nearest project context) and optional `check`: `directory`, `json_object`, `contains_any` or `contains_all`. Without a check the marker must be non-empty UTF-8 text |
| `id`, `version`, `family`, `category`, `regeneration` | Rule identity and classification. `category` is one of `rebuildable_output`, `reacquirable_dependency`, `disposable_cache_candidate`, `temporary_artifact`, `application_state`, `tool_managed_cache` |
| `scope` | `project` (selector relative to the nearest boundary), `bound_global` or `bound_application` (exact or legacy cache bindings) |
| `selector`, `root_name` | Candidate path pattern; `root_name` additionally requires a bound root's leaf name |
| `context_markers`, `context_match` | Owner markers required beside the nearest boundary (`all` or `any`) |
| `requires_dependency` | Dependency that must appear in the nearest `package.json` `dependencies`/`devDependencies` |
| `max_manifest_bytes` | Read bound for context manifests (at most 65536) |
| `structure_any` | Bounded literal/glob structural signatures (at most 16) |
| `structure_validator` | Per-match check: `homebrew_download_key` (SHA-256-shaped regular-file key, no partial suffix) or `artifact_header` (regular ZIP/POM/Go-module header). CACHEDIR.TAG signatures, `.class` magic and pinned CPython bytecode headers are checked for every rule by file name |
| `validator` | Whole-root check: `npm_cacache_integrity`, `pnpm_v11_store`, `uv_cache_layout`, `playwright_registry`. Every `tool_managed_cache` rule must name one |
| `signature_note` | Evidence appended once structure and validator are confirmed |
| `title`, `guidance` | User-facing title and guidance overriding the family/category defaults |
| `maintenance_command` | Inert command template for the user's installed tool; `{root}` is replaced by the shell-quoted root. Never run |
| `locators[]` | Conventional discovery: `env` (first set variable wins; `append` and `first_list_item` per variable; a set non-absolute value disables the locator), `unless_env`, `~/`-relative `fallback`, `append`, `provenance` and `env_provenance` |
| `profile_locator` | `owner` directory whose `Default`, `System Profile` and `Profile N` `Cache` subtrees are recognized without reading profile state |

Pack 1.4.0 removed the unused `always_review` and `reference_ids` fields: every classification already requires review, and source references live in [sources](sources.md). Behavior is unchanged from 1.3.0.

## Rule contract

| Field | Contract |
| --- | --- |
| ID and version | Stable identity and independently changing rule revision |
| Schema and pack version | Compatibility and reproducibility of evaluation |
| Owner/context | Ecosystem/application identity, project boundaries, required markers |
| Candidate selector | Context-relative paths or validated global locations |
| Structural predicates | Bounded checks that support ownership/type |
| Disqualifiers | Conflicting context, local modifications, unresolved links, stateful content |
| Classification | Artifact category without an automatic deletion claim |
| Confidence | Supporting/conflicting evidence and high/medium/low label |
| Regeneration | Tool/source/network requirements and meaningful cost |
| Allowed recommendations | Cleanup, exclude, include, review; subject to action policy |
| Explanation | Specific user-facing reason and consequences |
| Fixtures | Positive, negative, ambiguous, nested, and version-specific examples |

Manifest existence, structural confirmation, and regeneration evidence should be recorded separately. Missing prerequisites can downgrade an exclusion/cleanup suggestion to review.

Owner/type confidence, modification evidence, regeneration confidence and action risk are separate values with provenance and freshness. An arbitrary project-provided marker cannot establish a trusted global/application owner or a regeneration receipt. Unknown, stale or incomplete inspection forces review rather than a clean-content conclusion.

Structural predicates must describe bounded roles and version-aware layouts rather than literal exemplar filenames. SP-005's real local probes exposed npm, Python-bytecode and Gradle-output misses despite complete synthetic recognition. Required native predicates include producer/cache-format boundaries, Python cache tags and magic/source context, and Gradle language/source-set output structure with class signatures. Their negative corpus includes malformed formats, symlinks, unrelated nested projects, custom paths without trusted binding and retained state.

## Required ecosystem inventory

| Family | Context evidence | Required candidates | Important exceptions |
| --- | --- | --- | --- |
| JavaScript/TypeScript | package.json, lockfiles, package-manager and workspace configuration | node_modules; .next/cache; .turbo container recognition with .turbo/cache action scope; npm, pnpm and Yarn caches; common framework build caches | Linked or patched dependencies, source/state mixed into output, committed Yarn zero-install/offline archives |
| Rust | Cargo.toml, workspace membership, tool-cache structure | target; Cargo build and registry caches; temporary compilation artifacts | Custom target locations, debug/release artifacts with retention value, modified or locally sourced dependencies |
| Python | pyproject.toml and other project metadata; pyvenv.cfg for environments | .venv, venv, __pycache__, .pytest_cache, .mypy_cache, .ruff_cache, .tox, .nox; pip and Poetry download caches | Editable installs, locally built/unpublished wheels, environment-local state and missing regeneration inputs |
| Swift Package Manager | Package.swift, workspace context, known cache structure | .build and recognized package build caches | Custom build paths, local dependencies, retained diagnostics/artifacts |
| Xcode | Project/workspace metadata and known DerivedData structure | DerivedData build/index/cache artifacts | Debug symbols, archives and unique artifacts must be distinguished from disposable build cache |
| Go | go.mod/go.work, known or explicitly configured cache locations | Build and module caches | Modified cache content, local modules, custom environment configuration |
| Gradle | settings/build manifests and Gradle directory structure | Project build outputs, .gradle and recognized global caches | Local publications, custom tasks storing user data, wrapper/tool downloads needed offline |
| Maven | pom.xml, Maven cache/repository structure | Build outputs; identify mixed local repository as application state without cleanup findings | Locally installed/unpublished repository artifacts can be unique |
| .NET | Project/solution metadata and build structure | bin, obj and recognized build intermediates | Custom output paths, deployed artifacts and state mixed with build output |

Tool settings can move caches. Dirlume may use bounded configuration parsing or explicit user-supplied locations. It must not run project commands merely to discover a path. The initial concrete framework/cache-location inventory and supported versions are deliverables of SP-005.

## Application caches

Application rules must establish both ownership and a known cache structure. They may use bundle identity, container association, and well-defined cache locations.

The rule inventory must distinguish:

- macOS-managed and application cache data.
- Downloadable content with an offline-use consequence.
- Application databases, profiles, authentication/session state, and user documents.
- Shared/group-container content with incomplete ownership evidence.

Library/Application Support, application containers, browser profiles, and package directories are not disposable by default. An application cache rule must scope a known cache subtree rather than recommend deleting its entire owner directory.

Chromium custom profiles can colocate cache and profile state; whole-profile cleanup is therefore invalid. JetBrains system/cache roots include Local History and need narrower cache-role predicates. Cargo home includes credentials and installed binaries, and Maven repositories may hold unpublished local artifacts. Strong owner recognition does not remove these state boundaries.

For a running application, the recommendation must describe regeneration/active-use risks and may require review or application closure. Dirlume must not terminate applications automatically.

[SP-005](spikes/005-classification-results.md) provides a named initial inventory and prototype: Xcode, Chrome, Chromium and IntelliJ cache candidates remain manual-review with synthetic application-version support. Safari is an unresolved inventory candidate with no actionable rule. Real fresh-profile/version fixtures remain a 1.0 release gate; the experiment is not a declaration of complete R-CLASS-003 behavior.

## Confidence and recommendations

High confidence requires consistent owner/context and structural evidence with no known disqualifier. Medium confidence means ownership is plausible but regeneration or contents need review. Low confidence means substantial ambiguity; it must not produce a default cleanup selection.

No classification automatically selects files for deletion. User labels protecting a root override bulk cleanup eligibility and remain visible alongside rule evidence.

A backup-exclusion recommendation must consider what would be lost if regeneration inputs, remote artifacts, or network access disappear. Source control status or a remote URL does not establish recoverability.

## Verification

Each rule must include its intended artifact, an unrelated directory with the same name, missing/broken manifests, nested workspace boundaries, custom locations where supported, and exception fixtures. Corpus tests must report false positive classifications separately from missed candidates.

See [AC-CLASS-001 through AC-CLASS-003](verification.md) and the SP-005 charter in the [spike backlog](spikes/README.md).

## Implemented cache-location follow-up

Rule pack 1.1.0 adds Homebrew download-cache roles and shared conventional/environment location discovery for selected Go, npm, Cargo, pip, pnpm and default-profile Chrome roles. Location alone remains insufficient: the matching bounded structure/signature rule still applies. Homebrew's regular-file key names establish a download role, not verified contents or regeneration; its cache root, installed packages and unrelated state are not classified as downloaded cache. Custom bindings remain available, and CLI discovery can be disabled. No producer or shell configuration executes during discovery. [Decision 0015](decisions/0015-cache-discovery-and-tool-cleanup.md) defines these boundaries and the separate Homebrew dry-run/external cleanup workflow. The subsequent managed-cache follow-up below defines uv support.

## Format and mixed-state follow-up

Rule pack 1.2.0 pins CPython 3.12–3.15 tag/magic pairs, validates all header flag bytes, accepts standard optimization suffixes and preserves dotted source stems. Adjacent source/project context remains required; freshness and executable payload validity remain unverified. Cache tags must carry their signature. Go/Gradle/Maven roles require regular artifact header evidence; Gradle discovery scopes only downloaded artifacts, while Maven repository recognition is application state rather than cleanup eligibility. Standard Chrome/Chromium profile Cache subtrees retain profile-state boundaries. [Decision 0016](decisions/0016-artifact-signatures-and-mixed-state.md) and [retained verification](implementation-evidence/verification-classifier-expansion.json) record the exact supported formats, controls and remaining gaps.


## Tool-managed caches and inspection diagnostics

Rule pack 1.3.0 adds `uv.cache` and `playwright.browsers` as `tool_managed_cache`, separate from generic cleanup categories and application state. Their `toolMaintenance` findings explain locks, client tracking, offline consequences and external maintenance. No generic cleanup or Spotlight exclusion finding is emitted. The app checks recognized role overlaps before both Trash planning and execution, including children and containing ancestors. Known managed selections disable Review Trash; a fresh policy check remains authoritative. Unsupported/unrecognized locations do not gain an exhaustive managed-cache guarantee, and standalone action-library APIs retain their separate contracts.

uv requires a regular signed CACHEDIR.TAG, regular `.lock`, `archive-v0`, and a wheels-v6/v7 pypi/index bucket. Playwright requires a local `.links` registry, a numeric completed Chromium/headless revision, and the current mac-arm64/mac-x64 browser path with a regular executable and supported thin 64-bit Mach-O header. Headers and markers are format hints, not full payload integrity, installed-version conformance or regeneration proof. Enumeration is bounded and follows no links. Older/universal/Firefox/WebKit-only browser layouts and unknown uv bucket versions remain unresolved.

Commands are inert guidance for the user's installed tool. uv pruning can remove centralized environments as well as unused cache entries. Playwright inventory can include other installations and does not identify unused browsers. No producer command runs for discovery, classification or removal policy. Commands are derived at CLI/UI presentation time rather than stored in recommendation/report text.

On-demand `Classifier.inspect` returns classifications plus structured reasons for non-directory/cloud/unavailable metadata, absent bindings, missing/incompatible/incomplete nearest project context, unconfirmed signatures and inspection limits. Successful classifications suppress irrelevant failed alternatives while retaining their own budget limits. `Classifier.classify` keeps the existing classification-only API for full-index analysis. Diagnostics never turn unknown or partial evidence into an assertion of absence. [Decision 0017](decisions/0017-managed-caches-and-inspection-diagnostics.md) and [verification](implementation-evidence/verification-managed-caches.json) record the exact scope.


## Indexed evaluation cost

`isCandidate` is an over-approximation using bundled artifact names, exact/legacy role bindings and supported profile locations. It is not classification evidence. Indexed analysis first streams bounded ID/path pages, obtains full payloads only for candidates, then rechecks their metadata and existing context/signature rules. Skipped IDs still receive explicit unknown/empty recommendation results, replacing old interpretations. Direct native walks are used only when no legacy overrides exist; annotated generations retain the combined view. Exact manifest names use set lookup, single-component wildcard predicates use fnmatch, and path globs retain their bounded recursive semantics. Diagnostics and ownership requirements are unchanged. CLI `--profile` records stage costs without paths. See [decision 0018](decisions/0018-scan-warnings-checkpoints-and-classification-performance.md).
