# Production implementation choices

Status: Accepted baseline; scan/storage implementation superseded by [0011](0011-native-scan-index.md). Release acceptance remains gated.

Date: 2026-10-27

The first production implementation uses Swift 6 modules and a SwiftUI executable packaged as a native arm64 macOS 27 application. A packaging script supplies the thin application bundle instead of duplicating the executable source in an Xcode project. SwiftPM's Xcode build system builds both the app and CLI. Their product names differ beyond capitalization because case-insensitive volumes otherwise collide.

SQLite is accessed through a small typed C adapter rather than GRDB. The writer uses bounded transactions, FULL synchronization and WAL; a separate bounded-cache reader keeps queries usable during worker writes. Parent/generation/sort and raw-path indexes support keyset pages; descendant aggregates are materialized before a generation completes. A process lease prevents concurrent scan writers and distinguishes another running scanner from an interrupted generation. This retains the SP-006 database semantics without adding a network-resolved dependency. Full application scale acceptance remains separate.

Enumeration uses iterative descriptor-held directory frames and native metadata, not the experimental bulk parser. Native `getattrlist` all-fork measurements validate returned masks/lengths before decoding. Raw names remain bytes; imported String paths preserve UTF-8 rather than passing through Foundation's normalizing filesystem representation. Foundation supplies supporting package/provider/volume information. Symlinks, mount triggers, disconnected boundaries and unavailable measures remain explicit. This correctness-first implementation can later adopt a separately verified bulk collector.

The table uses SwiftUI's native macOS Table, and a bounded SwiftUI treemap lays out off the main actor. Owned-window rendering has been inspected independently of keyboard/VoiceOver task evidence. Bitmap transparency is composited onto the app's window background; this is not desktop capture. No global Accessibility, Screen Recording or Automation grants are needed.

The production policy evaluator is a pinned Go helper containing the official restic matcher. Only the internal errors import is adapted. The Swift parent supplies bounded literal requests, drains both process pipes, terminates overdue matching, and converts every failure to unknown. The retained oracle corpus now checks the shipped helper, including its error results; the rejected regex implementation is not used. Local backend identity/metadata commands require an explicitly selected executable and credential-file reference. No shell, password command, hook or transport override is imported/executed.

Artifact rules are independently versioned, declarative selectors plus bounded native signature predicates. Owner evidence is separate from regeneration/modification evidence. All findings require review. Typed predicates address the measured Python/npm/pnpm/Gradle layout misses. Custom cache roles require an explicit directory/owner/provenance binding. A structural match is not a claim of full producer/application version conformance; controlled real-app corpus evidence remains required.

Actions implement the SP-004 reversible stage protocol with full content/metadata/descendant integration, explicit retained-copy checks, boot/volume/ancestor preconditions, persisted intent, exclusive capture and collision-safe restoration. Registered engine/recovery roots are protected. Local APFS/HFS+ captures exclude multiply linked, package/provider and unresolved metadata scopes. Quiescence remains an assumption, not a live-filesystem content freeze. An interrupted final Trash without a returned location can remain outcomeUnknown. Signed-app and power-loss matrices remain gates.

These decisions permit implementation and bounded local validation. They do not waive any release gate in verification.md or imply that an unavailable required feature has passed acceptance.
