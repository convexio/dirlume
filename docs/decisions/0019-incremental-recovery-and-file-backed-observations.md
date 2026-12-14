# Incremental recovery and file-backed observations

Status: Accepted

Date: 2026-10-28

## Context

[Decision 0018](0018-scan-warnings-checkpoints-and-classification-performance.md) fixed warning-bearing refreshes and removed browse indexes from periodic saves. Its Home scan still peaked at 2.50 GB RSS, and each checkpoint rewrote the accumulated record/name buffers while holding the append lock. Index sorting and checksum/validation passes could also make an entire mapped snapshot resident.

The accepted follow-up is to reduce large-scan memory and repeated checkpoint IO without weakening interrupted-scan validation, identifier reservation or completed-snapshot compatibility.

## Observation storage and readers

Keep ordinary scans on heap buffers. The scanner's record allocation budget is 256 MiB; names use 64 MiB. Above these budgets, spill each arena to a private preallocated local APFS work file in the index directory. Open its parent without following symlinks, create exclusively with mode 0600 and unlink immediately. The held descriptor owns the work file until collection finishes or the process exits; it is not a recovery artifact.

Reserve physical storage with `F_PREALLOCATE`/`F_ALLOCATEALL` before extending and mapping a file. Allocation and IO failures remain returned errors, including disk-full failures. Unsupported work filesystems or initial preallocation capabilities retain heap storage. Larger mappings grow in 32 MiB steps. Work mappings periodically synchronize and replace their mapping to release this process's old resident pages while retaining observations. A replacement mapping is acquired before releasing the old one, so a mapping failure leaves its buffer usable.

Finalization and index construction gather compact numeric, parent, name and hard-link keys rather than repeatedly faulting random full records during sorts. Preserve raw-name ordering, deterministic lexical hard-link ownership, aggregates and every existing browse order. Final snapshot writes and opening validation stream bounded chunks. Read-only snapshots retain their descriptor and replace mappings between bounded passes, including SQLite cursor advancement. Mapped column values must use `SQLITE_TRANSIENT`; neither a cursor nor a caller may retain a raw pointer across replacement. An interleaved-cursor test retains a SQLite result while another cursor triggers repeated recycling.

This lowers observed process residency, not total filesystem cache use, and is **not a fixed RAM limit**. Compact index/key arrays, active pages, heap budgets and allocator caches still depend on the workload. Name sorting in a very wide directory can retain its name pages. Non-APFS work storage can retain the original heap scaling. Temporary work files add disk IO and reserved space alongside the checkpoint journal and final snapshot; only the journal and final snapshot are durable evidence.

The implementation follows the local `fcntl(2)`/`msync(2)` contracts. Apple's [mapping guide](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemAdvancedPT/MappingFilesIntoMemory/MappingFilesIntoMemory.html) describes paging and large sequential-access tradeoffs. Work mappings are restricted to local APFS; this does not add removable/network mapping support.

## Append-only recovery journal

Keep the existing `.dls.checkpoint-next` and `.dls.checkpoint` artifact names. New journal v1 has a distinct magic and contains ordered frames: generation/ID/root identity, cumulative provisional statistics, base counts, newly observed records/names, and patches for earlier directory errors. Records do not move and collection does not aggregate/deduplicate them before finalization. Error patches cover the only earlier-record mutations that need recovery.

Each frame binds its sequence, lengths and predecessor digest with SHA-256. Write and `fsync` its header/payload before writing a commit footer, then `fsync` the footer. Exclusively rename the first committed staged journal to its checkpoint name and synchronize the parent directory before acknowledging it. Later commits append through the held descriptor; committed bytes are never rewritten. Saves still hold the collector lock, but later frames contain only new observations and patches. The existing 60-second minimum, measured-cost adaptive backoff, nonfatal periodic-IO warning and required final durable publication remain.

Recovery reads bounded chunks into observation arenas. It validates lengths and overflow, frame order/hash chain, generation/first ID/root-table stability, count/name deltas, provisional state, patch bounds/kinds and reconstructed record/path topology. Paths require absolute selected roots and single-component child names; extra unlisted roots, `.`/`..`, separators and embedded NULs are refused. A short, physically incomplete last frame is ignored only if an earlier valid commit exists. A complete corrupt, reordered, cross-generation or semantically invalid frame prevents promotion; there is no silent rollback around corruption. An uncommitted first frame is never promoted.

Only after validation does recovery build browse indexes and exclusively publish an interrupted provisional snapshot. The real index store reserves identifiers for every recovered observation before a subsequent scan. There is no automatic scan resumption. Older whole-observation v1 and indexed v2 checkpoints remain recoverable. Completed immutable `.dls` format v2, SQLite schema 3, rule pack 1.3.0 and action contracts are unchanged.

`fsync`, checksums and process-interruption tests do not establish physical power-loss durability. Recovery indexing and statistics validation remain linear work; the journal does not make recovery instantaneous.

## Evidence

The stable 10-million-entry synthetic storage fixture runs four increasing checkpoints, hard-link finalization, every browse-index build, final publication and full reopen validation. Three interleaved runs compare against `63dd2f8`. Final snapshot bytes are identical. Median CLI-fixture peak RSS falls from 3,805,118,464 to 794,525,696 bytes; checkpoint writes fall from 4,151,289,872 to 1,660,004,770 bytes. Median wall time falls from 9.41 to 6.77 seconds. This is a warm owned storage workload, not filesystem enumeration or full-app performance.

A separate owned million-file scan fixture retains the fast heap path: the twelve-worker CLI median is 1.25 seconds versus 1.29 seconds before, with 1,001,001 entries and no warnings. Its peak RSS is approximately 213 MB versus 202 MB before; the compact scratch structures do not reduce memory at every size.

The separately authorized live Home scan completes 11,626,705 entries with finalized totals and five collection warnings in 99.74 seconds. Peak CLI RSS is 660,619,264 bytes, versus the preceding live run's 2,502,574,080 bytes. One checkpoint writes 1,323,846,100 bytes in 0.73 seconds. Counts, cache and filesystem activity differ, so these live elapsed times are observations rather than a controlled speed comparison. A largest-200 browse takes 3.30 seconds/98 MB RSS; classification takes 33.48 seconds/144 MB RSS and produces 6,107 recognized locations. These include snapshot opening/validation; they do not establish a navigation p95 or recognition rate. Classification rules are unchanged. The dedicated index is outside Home and does not replace the user's catalog.

All 107 Swift tests and 70 CLI checks pass. AddressSanitizer/UBSan and ThreadSanitizer cover delta/error-only frames, truncated tails, corrupted/reordered frames, invalid paths/roots/patches, staged recovery, allocation failure preserving old buffers, 700,000-record spill/growth/reconstruction and interleaved SQLite cursors. An instrumented process exits immediately after two committed frames; the real Swift index store recovers all IDs and allocates the next scan above them. Owned light/dark minimum-size renders show the expanded recovery explanation. [Retained verification](../implementation-evidence/verification-incremental-storage.json) separates controlled fixtures, live observations, hashes and remaining gates.

## Remaining work

Inspect repeated classification context/signature work and explicit-unknown persistence next. Further memory work can target the compact index arrays if larger supported workloads justify external sorting. Physical power-loss, removable/provider matrices, signed installation, native keyboard/VoiceOver, participant tasks and full-application performance retain their existing acceptance scope.
