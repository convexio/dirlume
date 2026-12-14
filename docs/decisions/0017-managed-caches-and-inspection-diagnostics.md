# Managed caches and inspection diagnostics

Status: Accepted for rule pack 1.3.0

Date: 2026-10-27

## Context

The host has uv shared dependency storage and Playwright browser installations that previous rules left unrecognized. uv requires its own locking/maintenance workflow. Playwright tracks project clients and browser revisions. Treating either as a generic disposable cache would bypass those mechanisms. Unrecognized folders also need more useful explanations than a generic absence of cleanup suggestions.

## Decision

Add a distinct `tool_managed_cache` category and `toolMaintenance` finding. Require discovered or explicit owner-role locations plus bounded local format evidence. Keep these roles outside generic cleanup and Spotlight exclusion recommendations. Existing backup-gap decisions remain independent.

Discover uv from an absolute UV_CACHE_DIR, then absolute XDG_CACHE_HOME/uv, then ~/.cache/uv. Require the regular CACHEDIR.TAG signature, regular `.lock`, `archive-v0` and a wheels-v6/v7 pypi/index directory. Do not inspect archived package payloads or acquire/interpret the lock. This is a supported layout predicate, not full uv-version conformance or proof that every cache entry is unused.

Discover Playwright from an absolute PLAYWRIGHT_BROWSERS_PATH or ~/Library/Caches/ms-playwright. Relative, empty or hermetic `0` overrides do not resolve to a shared root. Require `.links`, a numeric Chromium/headless revision with a regular INSTALLATION_COMPLETE marker, and the current mac-arm64/mac-x64 executable path with a regular executable and thin 64-bit ARM64/x64 Mach-O MH_EXECUTE header. Inspect at most 64 root names; disclose partial evidence. Do not launch a browser, read link payloads or infer required/unused revisions. Older layouts, universal binaries and Firefox/WebKit-only stores remain unresolved.

Show inert shell-quoted commands for an already installed CLI: `uv --cache-dir '<root>' cache prune`, or `PLAYWRIGHT_BROWSERS_PATH='<root>' playwright install --list`. uv pruning can remove centralized environments as well as unused cache entries, with offline consequences. Playwright inventory can include other installations and is not an unused-browser verdict. Never invoke these commands in Dirlume; no npx/download or blanket uninstall suggestion is needed. Derive commands only when rendering CLI/UI output, so recommendation reports do not acquire path-bearing command strings.

At the app's Trash planning and execution boundaries, freshly classify configured/discovered managed roots intersecting a target in either direction. Refuse recognized root/descendant/containing-ancestor targets before the plan builder or executor. Disable Review Trash for overlaps already known from findings or the inspector. This is a scoped app policy, not an exhaustive detector of unsupported managed locations or a change to standalone action-library APIs. Existing action capture and recovery guards remain in force.

Add `Classifier.inspect` for structured diagnostics alongside classifications. Distinguish missing owner bindings, missing/incompatible/incompletely inspected nearest project boundaries, unsupported/unreadable structural evidence and bounded inspection. Never borrow an outer owner past an incomplete/malformed nearer boundary. Positive results retain relevant budget diagnostics and suppress failed alternatives. `classify` remains the classification-only API used for full indexed analysis; no detailed diagnostic walk is added to every indexed entry.

Version the pack as 1.3.0 and location semantics as 3 so persisted interpretation is recomputed.

## Alternatives and consequences

Generic Trash recommendations were rejected because owner tools coordinate shared cache state. Automatically invoking maintenance was deferred: executable/version selection and effect previews require a separate workflow, and Playwright inventory alone is not cleanup planning. Withholding all recognition would conceal useful ownership information. A full diagnostic pass over every indexed location was rejected for this iteration; on-demand inspection answers the immediate question without storing a large unresolved-result corpus.

Selected host probes recognize both managed roles, while owned fixtures test malformed signatures, markers, links, location overrides and both action boundaries. The reused dated index preserves prior positives but skips changed metadata; it cannot establish complete recall, reclaimable space or controlled speed. See [retained verification](../implementation-evidence/verification-managed-caches.json).

Affected contracts: contextual artifact classification and recommendation/action separation in [classification rules](../classification-rules.md), action review and [verification](../verification.md). Native accessibility, installed producer-version conformance and release-certification gates remain open.

## Primary sources

- [uv cache safety, locations and pruning](https://docs.astral.sh/uv/concepts/cache/).
- [uv cache layout implementation](https://github.com/astral-sh/uv/blob/main/crates/uv-cache/src/lib.rs).
- [Playwright browser inventory, client tracking and paths](https://playwright.dev/docs/browsers).
- [Playwright browser registry layouts](https://github.com/microsoft/playwright/blob/main/packages/playwright-core/src/server/registry/index.ts).
