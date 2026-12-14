# Cache recognition, inspection and tool-managed cleanup

This page describes what the implemented classifier recognizes and what its results mean. The rule contracts are in [classification rules](classification-rules.md); boundaries are recorded in decisions [0015](decisions/0015-cache-discovery-and-tool-cleanup.md), [0016](decisions/0016-artifact-signatures-and-mixed-state.md) and [0017](decisions/0017-managed-caches-and-inspection-diagnostics.md).

## Recognition and cleanup are separate

A recognized location is evidence for review, never permission to delete. Classification explains ownership and regeneration uncertainty, and every result requires review. CLI inspection reports `cleanupCandidate`; `true` means a recognized artifact category can be reviewed, not that deletion is authorized or recovery is established.

Maven local repositories are identified as mixed application state. They may contain unique unpublished artifacts, so they get an inspector explanation but no automatic cleanup finding.

## Project contexts

Bounded project-context analysis covers JavaScript, Rust, Python, Swift/Xcode, Go, Gradle, Maven and .NET. Folders whose names cannot match project rules skip project-context discovery. Custom tool or application cache directories can be bound to explicit roles in the app or with the CLI option `--bind-cache RULE=/absolute/path`.

## Discovered cache roles

The app and CLI locate known roles for Go build and module downloads, npm, Cargo, pip, pnpm, Homebrew, narrow Gradle downloads and standard Chrome/Chromium profile caches. Conventional macOS paths and supported absolute environment overrides only locate candidates; bounded structural evidence is still required. No producer command, project code or shell configuration runs during discovery.

- `--no-discovery` turns these locators off in CLI inspection and classification. Explicit `--bind-cache` bindings still work. `dirlume rules` lists the supported rule IDs.
- Chrome/Chromium discovery covers the Default, System Profile and numeric `Profile N` Cache subtrees. Custom profiles, other channels and configuration files are not discovered automatically.

## Format signatures

- CPython bytecode supports the pinned 3.12–3.15 release formats: exact tags, all header flag bytes, standard optimization suffixes and dotted adjacent source names inside a valid Python project context. Unsupported or custom tags stay unknown. Bytecode is never executed.
- `CACHEDIR.TAG` checks validate the signature, not just the filename. A local regular tag file with the required signature yields `declared-cache`; owner and regeneration remain unverified.
- Go, Gradle and Maven artifact checks require regular files with ZIP, POM or module-header evidence. They do not claim full payload integrity.
- Homebrew download recognition validates the location and regular-file download-key names, not payload integrity or package availability.

## Tool-managed caches

uv shared caches and supported Playwright Chromium stores are **tool-managed caches**. Suggestions and the inspector explain their shared state and show commands for an already installed CLI: `uv cache prune`, or a Playwright browser inventory. Dirlume never runs these commands.

These locations produce neither generic cleanup nor Spotlight suggestions. Direct Trash planning and execution refuse recognized roots, their descendants and containing ancestors, and Trash review is disabled for known managed selections.

- uv: an absolute `UV_CACHE_DIR`, then `$XDG_CACHE_HOME/uv`, then `~/.cache/uv`.
- Playwright: an absolute `PLAYWRIGHT_BROWSERS_PATH`, or `~/Library/Caches/ms-playwright`. Hermetic mode `0` is left unresolved.

## Inspection results

`dirlume inspect` checks only the named paths with bounded context and signature evidence. It does not scan recursively or calculate folder sizes, and it never writes. Each path yields one JSON line.

| `status` | Meaning |
| --- | --- |
| `recognized` | A contextual tool rule matched. |
| `declared-cache` | A local regular `CACHEDIR.TAG` has the required signature; owner and regeneration are unverified. |
| `location-only` | A conventional user cache or macOS temporary location. Contents can include active or retained work. |
| `unrecognized` | Anything else. |

Each result also carries `toolManaged`, inert `maintenanceCommands` and structured `diagnostics` (`code`, optional `ruleID`, `message`). Diagnostics explain missing owner context, unconfirmed structure or inspection limits. They are bounded observations, not proof of absence. The app's inspector shows the same reasons. Full indexed classification uses a lighter classification-only evaluation; diagnostics are computed on demand.

## Indexed classification

`dirlume classify` (and the app's analysis) checks indexed directory tokens against live metadata. Stale locations are counted instead of receiving current evidence. Analysis writes are batched. Unknown results are persisted, and old matches are cleared when their evidence stops matching. Literal manifest lookups and candidate filtering reduce work without relaxing ownership, nearest-boundary or signature checks. Classifications are cached per rule pack version, bindings and discovery setting; `report` reads only results stored for the same combination.

## Homebrew cleanup preview

A Homebrew download-cache finding offers a cleanup review in Suggestions and the inspector. Choose the Homebrew executable, run its dry-run preview, read stdout and warnings, then copy the matching cleanup command to Terminal. Dirlume only executes the preview.

- The preview uses local formula definitions, keeps warnings, disables automatic updates, analytics and dependency autoremoval, and uses the selected cache root. Copied commands keep the same controlled environment.
- No aggressive `--prune=all` or scrub mode is selected.
- Homebrew may also remove old installed versions, logs and stale links outside the download cache. That external cleanup has no Dirlume Trash recovery.
- Existing filenames, partial enumeration and scan sizes do not authorize deletion. The whole Homebrew cache is never classified, only its `downloads` directory.

The CLI equivalent is `dirlume brew-cleanup-preview`; see [the CLI reference](cli.md).

## Host probe

`python3 scripts/probe-host-classification.py --output .build/host-probe` repeats a read-only probe of common host locations; `--scan` adds a dedicated index and size measurements. The output contains local paths, so choose a directory outside the inspected roots. The probe never runs cleanup, tool or project commands and never changes settings. Its location list is a diagnostic sample, not discovery of every cache.
