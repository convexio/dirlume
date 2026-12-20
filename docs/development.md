# Development

Build on **macOS 15.0 or later** on Apple silicon with Xcode command-line tools, Swift 6.2 or later (see [Package.swift](../Package.swift)) and Python 3.

## Verify

Run `mise run check` for the full local suite. It combines `mise run check:docs`, `mise run lint` (requires Gitleaks) and `mise run test`. On macOS, the test task runs [`./scripts/verify.sh`](../scripts/verify.sh). You can also run that script directly for just the native checks.

The script runs the following checks in order.

1. `scripts/check-native-safety.sh` exercises the C collector, journal and checkpoints under AddressSanitizer and UBSan.
2. `swift test --scratch-path .build/check` runs the Swift tests.
3. The script builds the debug `dirlume-cli` and runs `scripts/check-cli-inspection.py` against temporary fixtures.
4. `scripts/check-python-classification.py` checks bytecode recognition and corrupted headers with the CPython 3.12–3.15 runtimes found on `PATH`. It writes `.build/check/python-classification.json`. If no supported runtime is available, the script skips this step.

### Native sanitizers

```sh
./scripts/check-native-safety.sh                     # AddressSanitizer + UBSan (default)
SANITIZER=thread ./scripts/check-native-safety.sh    # ThreadSanitizer
NATIVE_SAFETY_DIR=.build/other-native-safety ./scripts/check-native-safety.sh
```

`NATIVE_SAFETY_DIR` (default `.build/native-safety`) separates build outputs for concurrent checkouts or agents. The fixtures compare bulk and portable enumeration, and cover hard links, resource forks, missing roots, checkpoint failure, cancellation and crash recovery.

## Build the app

```sh
./scripts/build-app.sh
open .build/Dirlume.app
```

The app is signed ad hoc unless `SIGNING_IDENTITY` names an installed signing identity. It is a local build, not a notarized distribution. `CONFIGURATION=debug` builds a debug app. The build manifest is written to `.build/build-manifest.json`. `scripts/notarize.sh` (needs `SIGNING_IDENTITY` and `NOTARY_PROFILE`) is only for use after the signed-app release gates.

## Render fixtures

Render fixtures are compiled into **debug builds only**. They draw the app's own window to a PNG without desktop capture or Accessibility, Screen Recording or Automation permissions. Build the debug app and locate it with SwiftPM.

```sh
swift build --scratch-path .build/check --product Dirlume
app="$(swift build --scratch-path .build/check --show-bin-path)/Dirlume"
"$app" --render-fixture .build/dirlume-preview.png
"$app" --render-fixture .build/dirlume-preview.png --minimum-preview   # 1000×680 points; default 1280×820
"$app" --render-fixture .build/dirlume-storage.png --storage-preview
"$app" --render-fixture .build/dirlume-startup.png --startup-preview
```

Fixture flags change with the UI; see `Sources/DirlumeApp/RenderFixtures.swift` for the current list and [verification](verification.md) for review guidance. Review fixtures build inert plans and never execute them.

## Benchmarks and probes

Build the release CLI with `./scripts/build-app.sh` before running these optional checks. They run separately from `verify.sh`.

```sh
# Synthetic production-schema benchmark on a dedicated empty index.
cli="$(swift build -c release --scratch-path .build/app --show-bin-path)/dirlume-cli"
"$cli" benchmark --database .build/benchmark/index.sqlite --count 1000000
# Real filesystem fixture (default 20,000 files/200 directories, three warm-cache runs).
python3 scripts/benchmark-scan.py --binary "$cli" --output .build/scan-benchmark.json
python3 scripts/benchmark-scan.py --binary "$cli" --files 100000 --shape mixed --rounds 7 --output .build/scan-mixed.json
# One million entries; --measure-rss includes /usr/bin/time overhead.
python3 scripts/benchmark-scan.py --binary "$cli" --files 1000000 --directories 1000 --file-bytes 0 --measure-rss --output .build/scan-million.json
# Component benchmarks against a baseline binary or git ref.
python3 scripts/benchmark-classification.py --binary "$cli" --baseline-binary OLD_CLI --output .build/classification.json
python3 scripts/benchmark-checkpoints.py --output .build/checkpoints.json
python3 scripts/benchmark-storage.py --output .build/storage.json
# Read-only probes of the host; absent results never prove exclusion.
python3 scripts/probe-spotlight.py --output .build/spotlight-platform.json
python3 scripts/probe-host-classification.py --binary "$cli" --output .build/host-probe
```

`benchmark-scan.py` does not scan your home directory. It compares one, twelve and automatic Dirlume workers, plus `ncdu` when installed; `--baseline-binary PATH` adds a previously built CLI. Dirlume collects richer metadata and persists an index while ncdu scans into memory, so these are different workloads. Host probe output contains local paths; write it outside the inspected roots.

Measurements from earlier phases are archived in [implementation evidence](implementation-evidence/README.md).
