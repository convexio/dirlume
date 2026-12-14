# Artifact signatures and mixed repository state

Status: Accepted for rule pack 1.2.0

Date: 2026-10-27

## Context

The host's cache trees contain substantial CPython 3.13/3.14 bytecode, but the original predicate supported only 3.12 and incorrectly reduced dotted source filenames to their first component. Go module downloads and Gradle artifacts needed manual location binding. Maven repositories combine downloaded artifacts with local publications, making an automatic cleanup recommendation inappropriate.

## Decision

Pin supported CPython release tags and header magic values:

| Cache tag | Release magic |
| --- | ---: |
| cpython-312 | 3531 |
| cpython-313 | 3571 |
| cpython-314 | 3627 |
| cpython-315 | 3666 |

Require an exact cache tag, a 16-byte header with matching magic/CRLF, no reserved bits across the full 32-bit flags field, and an adjacent regular source file. Support standard unoptimized/opt-1/opt-2 names and preserve dots in source stems. Keep nearest Python project boundaries. Unsupported versions, custom tags such as pytest rewrite tags, missing source, malformed headers and symlinks cannot establish this role. Never load/execute marshalled bytecode. Header and source presence do not establish freshness, integrity or recoverability.

Validate CACHEDIR.TAG structural evidence using its actual regular-file signature, rather than its basename alone. Other independently successful structural alternatives retain their existing behavior. A valid declaration still does not prove trusted ownership or regeneration.

Discover Go's `cache/download` role below GOMODCACHE, the first GOPATH entry, or the conventional module cache. Recognize only the Gradle `caches/modules-2/files-2.1` download subtree under GRADLE_USER_HOME or the conventional home; exclude global configuration, initialization scripts and unrelated caches. Require regular artifacts with bounded ZIP, POM or module-header evidence. POM inspection does not expand entities or execute XML/project content; prolog processing is bounded. These checks are not full payload integrity or dependency-availability verification. Existing explicit legacy role bindings remain supported.

Identify the conventional Maven local repository, but classify it as application state. It may include unpublished or locally installed artifacts. Cleanup findings use an explicit set of artifact categories; application state and unknown categories cannot create those findings. Backup-gap recommendations remain independent. The inspector and reports retain the recognition, explanation and uncertainty; the CLI separately reports `cleanupCandidate: false`. Deliberate manual file operations remain separate from automatic suggestions.

Recognize Cache subtrees for Default, System Profile and numeric Profile N under the conventional Chrome/Chromium cache roots. Resolve candidate paths without enumerating profiles or reading history, cookies or credentials. Existing cache structure checks and no-follow handling still apply. Arbitrary custom names/locations and other browser channels need explicit bindings. Never classify the profile root as a disposable cache.

The app's analysis key uses rule pack 1.2.0 and location semantics version 2. Old cached interpretation cannot silently supply the new recommendations.

## Evidence and limits

The owned producer harness uses four installed Python runtimes with isolated/no-site/no-automatic-cache flags, compiling only authored fixtures. It covers dotted/plain source names, optimization levels 0/1/2 and timestamp/checked-hash/unchecked-hash modes. The classifier recognizes 72 generated cases and rejects eight corrupted-header cases. Synthetic controls cover unsupported formats, all flag bytes, offset Data inputs, missing source, unrelated/nested projects, cache-tag forgery and symlinks.

Host probes recognize the new Go and Gradle roles and Maven state without running producers. Standard browser profile expansion is covered by owned fixtures; not every supported profile exists on this host. A repeated indexed pass adds 94 Python locations while retaining the previous 592 positive path/rule sets. It skips stale observations and does not measure host-wide recall, reclaimable space or controlled speed. Raw host paths and output remain local.

## Primary sources

- CPython [3.12](https://github.com/python/cpython/blob/v3.12.0/Lib/importlib/_bootstrap_external.py), [3.13](https://github.com/python/cpython/blob/v3.13.0/Lib/importlib/_bootstrap_external.py), [3.14](https://github.com/python/cpython/blob/v3.14.0/Include/internal/pycore_magic_number.h), [3.15](https://github.com/python/cpython/blob/v3.15.0/Include/internal/pycore_magic_number.h).
- [Gradle directory/cache roles](https://docs.gradle.org/current/userguide/directory_layout.html).
- [Go module cache](https://go.dev/ref/mod#module-cache).
- [Maven Install Plugin](https://maven.apache.org/plugins/maven-install-plugin/).
- Chromium [profile constants](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/common/chrome_constants.h) and [data/cache locations](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/user_data_dir.md).
- [Cache directory tag format](https://bford.info/cachedir/).
