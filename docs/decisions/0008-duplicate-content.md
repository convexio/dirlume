# Duplicate content equality and metadata safety

Status: Accepted for the measured local content contract

Evidence: [SP-007 findings](../spikes/007-duplicate-content-results.md)

## Decision

Use a versioned, tagged and length-delimited data/resource-fork SHA-256 envelope. Normalize absent and empty logical resource forks to the same zero-length content stream. Keep candidate sampling separate from completed full-content evidence.

Hard links share an object; clones do not. Storage representation must not alter logical content equality. Keep metadata compatibility and retained-copy eligibility separate from digest equality, with unknown fields requiring review.

Require fresh descriptor binding and before/after content/resource-aware change evidence. Do not reuse a two-fork digest solely from size/mtime or a data-fork generation identifier.

## Limits

The tested inline-zlib compressed fixture is not a complete compression/provider compatibility declaration. Unsupported resource-fork offsets, unknown provider behavior or unverified metadata remain unresolved. SP-004 defines the separate live-filesystem action boundary.
