# Command-line reference

The Swift package builds `dirlume-cli`. The product name avoids a `Dirlume`/`dirlume` collision on case-insensitive volumes; its help text calls itself `dirlume`. Run it with `swift run dirlume-cli …` or use the built binary (`.build/app/out/Products/Release/dirlume-cli` after `./scripts/build-app.sh`).

The CLI prints data to stdout and diagnostics or progress to stderr. It does not execute imported commands or cleanup plans; actions are reviewed in the app. It does not need the native app or the app's index: use any database path you choose, outside the scanned roots.

## Exit status

| Status | Meaning |
| --- | --- |
| 0 | Success |
| 1 | Error, failed scan, or incomplete Homebrew preview |
| 2 | Usage error, including invalid or out-of-range numeric values (for example `--limit 0` or `-t 64`) |
| 130 | Cancelled (SIGINT; SIGTERM also cancels `scan`). A cancelled scan still publishes its partial observations as a cancelled generation. |

## Commands

`--generation N` (1 or more) selects a scan generation; without it, the most recent generation is used.

### scan

```
dirlume scan --database PATH [-x] [-t 0…32 | --threads 0…32] [--progress] ROOT…
```

Scans one or more absolute roots into the database and prints the session as JSON. `-t`/`--threads` sets the worker limit; `0` (default) is automatic. Each root always stays on its own filesystem; `-x`/`--one-file-system` is accepted for clarity and changes nothing. Progress goes to stderr when `--progress` is given or stderr is a terminal. More than 32 roots after nesting normalization is an error. See [scanning](scanning.md).

### list

```
dirlume list --database PATH [--generation N] [--parent ID] [--largest] [--limit 1…500]
```

Prints one page of entries (default 200). `--parent` selects a directory by ID; `--largest` lists the largest files.

### issues

```
dirlume issues --database PATH [--generation N] [--limit 1…1000]
```

Prints locations marked during collection (changed, unreadable or skipped), default 200.

### inspect

```
dirlume inspect [--no-discovery] [--bind-cache RULE=/absolute/path]… PATH…
```

Inspects named live locations without an index and prints one JSON line per path. No recursive scan, no folder totals, no writes. See [recognition](recognition.md) for the meaning of `status`, `cleanupCandidate`, `toolManaged`, `maintenanceCommands` and `diagnostics`.

### rules

Prints the bundled classification rules (snake_case fields as in the rule pack), including the IDs accepted by `--bind-cache`.

### classify

```
dirlume classify --database PATH [--generation N] [--no-discovery] [--bind-cache RULE=/absolute/path]… [--jsonl] [--profile]
```

Classifies indexed directories against fresh metadata and stores the results. The summary contains `matches`, `locations`, `staleLocations` (stale candidates), `candidateLocations` (paths selected for fresh metadata/context checks) and `skippedLocations` (paths outside supported roles). `--jsonl` streams each recognized location with finalized indexed totals when available, then the summary as the last line. `--profile` writes stage timings (index/filtering, metadata, rules, persistence, output) as JSON to stderr.

### brew-cleanup-preview

```
dirlume brew-cleanup-preview --brew /absolute/path [--cache /absolute/path]
```

Runs only `brew cleanup --dry-run` in a controlled environment and prints one JSON document. `--cache` is the Homebrew cache root (the parent of `downloads`); it defaults to the discovered cache. Exits 1 if the preview is incomplete.

### duplicates

```
dirlume duplicates --database PATH [--generation N]
```

Runs exact-content duplicate analysis on the indexed generation. Zero-byte files are not reported as duplicates.

### report

```
dirlume report --database PATH --output PATH [--generation N] [--no-discovery] [--bind-cache RULE=/absolute/path]… [--markdown] [--full-paths]
```

Streams a complete generation report as versioned JSON, or Markdown with `--markdown`. Paths are redacted unless `--full-paths` is given. The report reads classifications stored for the same rule pack, bindings and discovery setting as `classify` or the app. A running scan must finish or be cancelled first.

### import-command

```
dirlume import-command --input PATH [--cwd PATH] --output PATH
```

Parses a literal restic command from a file into a backup definition. The command is never executed.

### audit

```
dirlume audit --database PATH --definition PATH [--generation N]
```

Evaluates a backup definition (JSON, at most 1 MiB) against every indexed entry with the bundled policy helper and prints counts per policy state.

### benchmark

```
dirlume benchmark --database NEW_PATH [--count 1…5000000]
```

Synthetic production-schema benchmark (default 1,000,000 entries). Use a new, dedicated database.

### tm-status, version, help

`tm-status` prints Time Machine status. `version` prints component versions. `help` (or no arguments) prints usage.

## Examples

```sh
db=/private/tmp/dirlume-index.sqlite
swift run dirlume-cli scan --database "$db" -t 12 --progress "$HOME"
swift run dirlume-cli list --database "$db" --largest
swift run dirlume-cli issues --database "$db" --generation 6 --limit 200
swift run dirlume-cli classify --database "$db" --jsonl --profile
swift run dirlume-cli classify --database "$db" --bind-cache "go.build=$HOME/Library/Caches/go-build" --jsonl
swift run dirlume-cli report --database "$db" --output /private/tmp/report.md --markdown

swift run dirlume-cli inspect "$HOME/Library/Caches/go-build" /private/tmp
swift run dirlume-cli inspect --bind-cache "go.build=$HOME/Library/Caches/go-build" "$HOME/Library/Caches/go-build"
swift run dirlume-cli inspect "$HOME/Library/Caches/Homebrew/downloads"
swift run dirlume-cli brew-cleanup-preview --brew /opt/homebrew/bin/brew
swift run dirlume-cli brew-cleanup-preview --brew /opt/homebrew/bin/brew --cache /absolute/Homebrew-cache
```
