# SP-007 exact duplicate content

Status: Inconclusive for the full filesystem/provider matrix; local fork semantics answered

Question: what must match for an exact content duplicate on macOS, and which differences constrain cleanup?

The investigation compares data/resource forks, empty versus absent forks, metadata, ACLs, tags, hard links, clones, sparse/compressed representations, staged sample collisions and mutations during read. It fixes a canonical envelope and records supported limits.

Results: [Duplicate content findings](007-duplicate-content-results.md)

Decision: [Content equality and metadata safety](../decisions/0008-duplicate-content.md)
