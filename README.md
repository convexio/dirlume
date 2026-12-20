# Dirlume

Dirlume is a native macOS disk explorer by [Convexio](https://www.convexio.de). It shows where space goes, recognizes regenerable developer caches and build artifacts, finds exact-content duplicates, suggests Spotlight exclusions, and audits Time Machine exclusions. It keeps measured usage, recognition, duplicates and backup exclusion evidence apart, and every change goes through a reviewed, reversible plan.

## Requirements

- macOS 15.0+ on Apple silicon
- Swift 6.2 or later, Xcode command-line tools and Python 3

Local analysis needs no network, account, or telemetry.

## Build and run

```sh
./scripts/build-app.sh      # ad-hoc signed local build in .build/Dirlume.app
open .build/Dirlume.app
./scripts/verify.sh         # native verification suite
```

See [development](docs/development.md) for the full local checks with `mise run check`.

## Features

- Fast scans of folders or whole volumes (`getattrlistbulk` on local APFS), with a sortable folder table, folder map and inspector
- Context-verified recognition of caches, dependencies and build outputs for common developer tools (JavaScript/TypeScript, Rust, Python, Swift/Xcode, Go, Gradle, Maven, .NET, Chrome/Chromium, IntelliJ, Homebrew, `uv`, Playwright), with explanations
- Exact-content duplicate finder (resource-fork and hard-link aware, dataless/iCloud-safe)
- Spotlight Search Privacy exclusion suggestions for large generated trees
- Optional Time Machine exclusion auditing and toggling (`CSBackupSetItemExcluded`, automatically honored by compatible backup tools such as [Seponio](https://www.seponio.com))
- Reviewed same-volume Trash actions with recovery journal, and Markdown/JSON reports

## CLI quick start

```sh
db=/private/tmp/dirlume-index.sqlite
swift run dirlume-cli scan --database "$db" --progress "$HOME"
swift run dirlume-cli list --database "$db" --largest
swift run dirlume-cli classify --database "$db" --jsonl
swift run dirlume-cli inspect "$HOME/Library/Caches/go-build"
swift run dirlume-cli report --database "$db" --output /private/tmp/report.md --markdown
swift run dirlume-cli tm-status
```

The CLI writes JSON to stdout and never executes cleanup. See the [CLI reference](docs/cli.md).

## Safety principles

- Scanning, classification and auditing are read-only. Dirlume never runs tool or project commands; Homebrew cleanup is only previewed with `--dry-run`.
- Recognizing a cache is not permission to delete it. Every cleanup is reviewed first.
- Actions revalidate the reviewed state, capture items on the same volume and use the native Trash. There is no permanent delete.
- Unknown, partial and stale evidence stays marked and never counts as proof that data is protected or disposable.
- No root access and no privileged helper.

## License

MIT — see [LICENSE](LICENSE).
