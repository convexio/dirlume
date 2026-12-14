# Cache locations and external tool cleanup

Status: Accepted for bounded macOS discovery and Homebrew preview

Date: 2026-10-27

## Context

The first authorized host probe needed explicit bindings for every global cache. Ordinary Homebrew downloads were not recognized, and the CLI could not help compare observed cache size with Homebrew's own cleanup policy. Location hints and CACHEDIR.TAG declarations remain useful evidence but do not establish owner, contents or recoverability.

## Decision

Share a deterministic location resolver between app and CLI. It proposes exact cache roles for Go, npm, Cargo, pip, pnpm, default-profile Chrome and Homebrew using conventional macOS paths and supported absolute environment overrides. Do not execute producers, project code, shell configuration or arbitrary commands to find locations. Explicit bindings remain supported; the CLI can disable discovery with `--no-discovery`. Current tool configuration files, custom profiles and unsupported store versions remain unresolved.

Locations are locators. Existing bounded structural/signature rules must still match. Never classify entire tool homes, browser profiles or the Homebrew cache root as disposable. Cache metadata includes a stable location/configuration fingerprint and rule-pack 1.1.0 in the app's analysis keys. Changing relevant preferences invalidates the pending Homebrew review and other dependent evidence. Unrelated environment values do not affect the resolver fingerprint.

The new Homebrew rule recognizes only a `downloads` subtree at an eligible location, with regular files named using a 64-character lowercase hexadecimal key followed by a download name. Links, directories and incomplete/partial/lock entries cannot establish the signature. Filenames are not verified payload checksums, and recognizing the tree does not imply that all contents are regenerable or removable. Uninspected contents remain explicit under bounded enumeration.

Homebrew findings offer a separate cleanup review. The user selects an executable and explicitly runs `cleanup --dry-run`. A bounded process runner captures stdout and warnings with timeout, cancellation and truncation information. Automatic updates, analytics and dependency autoremoval are disabled. The cache root is explicit; preview and copied commands use the same controlled environment. An incomplete result cannot enable the cleanup-command copy action. A protected location also disables that action.

The app and CLI execute only the preview. After a completed preview, the app can copy the corresponding cleanup command for external execution. Homebrew's normal cleanup can affect old installed versions, logs and links beyond the download cache. Those effects are visible in the review; they have no Dirlume Trash journal or restore guarantee. No aggressive prune/scrub mode is selected. Dirlume does not parse Homebrew prose into a trusted deletion manifest or treat its space estimate as measured allocation/reclaimability.

Candidate filtering uses exact project leaf-name sets, fallback glob leaves, and an index of exact cache-role bindings before context discovery. Legacy parent-layout bindings retain their existing matching behavior. App/CLI persistence batches up to 256 directory analyses rather than committing each empty result individually. Fresh tokens are still checked, nearest incomplete/malformed project boundaries remain barriers, and signature paths cannot cross symlinked ancestors.

## Verification and limits

Owned tests cover conventional and overridden locations, deterministic identity, owner/state boundaries, opt-out, malformed download keys, partial files/links/directories, quoted command paths, fixed dry-run arguments and environment preservation. The actual app workflow checks batched analysis, generation/cache restrictions, stale evidence refusal and pending-review invalidation. The owned view renderer uses a disposable fake executable, not the real Homebrew installation.

The host probe compares automatic and explicit recognition for a selected sample. A full indexed pass includes all observed directories, while changed locations remain unclassified. These observations do not measure a host-wide recognition rate. Read-only Homebrew preview output stays local; the retained manifest contains aggregate results only. Native sheet focus, keyboard/VoiceOver and user comprehension remain manual checks.

uv remains a declared cache rather than a tool classification. Its documented cache locking and tool-mediated cleanup need a separate supported workflow; generic Trash suggestions would be inappropriate. No host cleanup was performed during this iteration.

## Primary references

- [Homebrew command reference](https://docs.brew.sh/Manpage#cleanup-options-formulacask-), including cache location/cleanup environment controls. The local Homebrew 7.0.11 `cmd/cleanup.rb`, `cleanup.rb` and download strategy implement the observed behavior.
- [Cargo home roles](https://doc.rust-lang.org/cargo/guide/cargo-home.html), including credentials/state boundaries and configurable locations.
- [npm cache configuration](https://docs.npmjs.com/cli/v11/using-npm/config/#cache).
- [pip cache locations and format limitations](https://pip.pypa.io/en/stable/topics/caching/).
- [Go build caching](https://pkg.go.dev/cmd/go#hdr-Build_and_test_caching).
- [pnpm settings](https://pnpm.io/settings).
- [uv cache safety and cleanup](https://docs.astral.sh/uv/concepts/cache/).
