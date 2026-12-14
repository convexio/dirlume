# SP-003 restic policy and snapshot fidelity results

Status: Inconclusive for the full charter; bounded local findings resolved

Date: 2026-10-27

Charter: [Restic fidelity](003-restic-fidelity.md)

## Result

The local restic 0.19.1 corpus passes **92 of 92 checks**, including **18 of 18 policy cases** and **13 of 13 literal exclusion-file round-trips**. An experimental native Swift matcher separately passes **142 of 142 version-pinned upstream static match, child-match and ordered-list examples**.

These results support a native Swift evaluator direction with a versioned conformance gate. They do not establish complete production compatibility, transport support, or the full filesystem/cloud option surface.

The most consequential finding is that a backup which exits 3 can produce a snapshot subsequently listed successfully with exit 0. Its snapshot JSON does not identify the unsuccessful backup run. **Listing completeness and backup-run outcome must be separate facts.**

## Environment and reproduction

| Item | Recorded value |
| --- | --- |
| Operating system | macOS 27.0.1, build 26A434 |
| Architecture | arm64 |
| Restic | 0.19.1, compiled with go1.26.5 on darwin/arm64 |
| Binary SHA-256 | 8317d5f53869f1b98fe72cc4928ac436551ad19c2ffd9920c26e34fa50ea6a3a |
| Python | 3.12.9 |
| Repository | Fresh local disposable repository; no inherited RESTIC configuration or credentials |
| Fixture lifecycle | Created below the harness .work directory and removed after execution |

The fixture snapshot timestamps were deliberately assigned for deterministic ordering. They are not claims about actual data age; real backup start/end times remain distinct.

Run the commands in the [harness README](../../spikes/sp003-restic/README.md). Retained evidence:

- [Oracle results and sanitized command outcomes](../../spikes/sp003-restic/evidence/results.json)
- [Native Swift matcher results and upstream reference hash](../../spikes/sp003-restic/evidence/swift-matcher-results.json)
- [Executed source and artifact hash manifest](../../spikes/sp003-restic/evidence/run-manifest.json)
- [Captured backup help](../../spikes/sp003-restic/evidence/backup-help.txt)
- [Captured listing help](../../spikes/sp003-restic/evidence/ls-help.txt)
- [Captured snapshot help](../../spikes/sp003-restic/evidence/snapshots-help.txt)

The native probe compiler version is recorded in its evidence file. No destination settings, real repository, user backup definition, cloud data or credentials were changed.

## Policy observations

| Case | Observed result |
| --- | --- |
| Suffix, component, recursive and absolute patterns | Prototype included-file sets agree with actual snapshots in the fixture |
| Ordered negation | A later negation can restore a matching file when its ancestor remains traversable |
| Excluded ancestor | Negating a descendant does not restore a file beneath an already pruned directory |
| Case-insensitive patterns | Expected fixture variants are excluded |
| Sensitive and insensitive groups | A negation in the insensitive group does not cancel an exclusion in the sensitive group |
| Exclusion-file ordering | File patterns append after direct sensitive patterns, even when the file argument appeared earlier in argv |
| Exclusion-file environment/whitespace | Bound variables expand and surrounding line whitespace is trimmed |
| UTF-16 policy file | BOM-marked UTF-16 patterns work in the fixture |
| Cache tags | Valid cache signature retains the tag and excludes other content; invalid tag does not establish a cache |
| Marker header | Matching header excludes content and retains the marker; wrong header does not match |
| Size threshold | 2k excludes the 2049-byte descendant fixture |
| Explicit file source | The directly supplied file remains included despite matching exclusion or size threshold |
| Filesystem/cloud flags | Ordinary same-volume files remain included; this does not test a real boundary or placeholder |

The option-group and source behaviors matter beyond individual glob matching. Production evaluation must preserve normalized option groups, source-list mode and explicit-source identity. A conventional glob engine plus a flat list of patterns is insufficient.

## Literal exclusion exports

All 13 tested targets excluded exactly their intended descendant file while retaining controls with similar names. Cases cover spaces, asterisk, question mark, brackets, backslash, standalone dollar, dollar-name expansion, braced expansion, leading/trailing basename whitespace, a hash prefix, Unicode and tab.

The tested encoder uses an absolute pattern, escapes matching metacharacters, doubles dollar signs before exclusion-file expansion, and encodes whitespace through single-character classes. In particular, a trailing space encoded as [ ] survives line trimming. A raw trailing space did not exclude the intended file.

A raw dollar followed by a valid variable name expands and misses the literal target. A standalone dollar followed by a dot was preserved in this version; this narrower observation corrected an initial negative-control assumption. The encoder consistently doubles both forms.

Line-feed/CR/NUL targets are conservatively rejected by this exclusion-file encoder. The raw source-list format successfully addresses a filename containing line feed, but that does not make the same filename representable by an exact line-delimited exclusion pattern.

An explicitly supplied file source cannot be excluded merely by adding a pattern. The policy preview must disclose that no-op and propose a source-definition change rather than claim the file will stop being backed up.

## Source lists and inert imports

Actual restic runs confirmed:

- Ordinary source-list comments and a wildcard expand into the intended files.
- Verbatim source lists retain a literal asterisk in a filename.
- Raw NUL-delimited source lists retain a newline in a filename.
- A raw source list without its final NUL fails.

The restricted command importer accepted and normalized a simple quoted invocation and round-tripped its normalized JSON. Sixteen hostile/unresolved inputs were rejected without creating a sentinel: command substitution, backticks, control operators, password commands, executable overrides, stdin commands, unknown flags, environment assignments, unresolved variables, unquoted tilde/glob/brace expansion, parentheses, and unquoted hash comments.

An explicit absolute working-directory binding is required even when sources appear absolute. Quote/escape provenance is inspected before tokenization; quoted literal metacharacters, parentheses and hash characters are inert, and relative literal sources resolve against the bound directory. Unquoted hash input is conservatively rejected rather than misinterpreting a shell comment as extra backup sources. Unquoted parentheses are rejected rather than normalizing shell syntax as a literal filename. This avoids mistaking an unresolved shell expression for a concrete eligible source.

This is a deliberately narrow prototype. It is not a general shell parser, does not import real wrapper definitions, and does not yet implement the entire normalized production schema.

## Snapshot selection and transport

Explicit host, tag and exact source-set filtering selected the relevant older snapshot instead of the globally latest snapshot from another cohort. Changed definition or mapping revisions produce unknown. Path remapping is explicit rather than inferred from matching basenames.

Synthetic timestamp controls compare parsed timezone-aware instants with nanosecond precision: 10:00+02:00 is older than 09:00Z, despite lexical ordering. Invalid or offset-less timestamps make selection unknown, and offset-less snapshot/node timestamps prevent semantic listing completion.

A directory-filtered listing without recursive traversal contained 13 nodes; the corresponding recursive listing contained 49. Queries used for subtree absence must record recursive scope and the exact mapped root.

The parser requires explicit transport completeness, a successful process exit, the expected full snapshot ID and source set, a valid snapshot header, recognized node types/required metadata, and a declared mapped scope. Ancestor directory records from unfiltered listings are distinguished from descendants. Unknown non-semantic fields are tolerated. Nonzero exit, malformed/truncated JSON, unknown message types, missing identity/type/size, out-of-scope nodes, and capture loss on a valid JSON-line boundary all prevent a complete-listing claim.

Restic's listing stream has no separate terminal completeness record. A collector must therefore establish lossless EOF and process completion independently; a retained prefix cannot become absence evidence even if its last line is valid JSON.

## Partial backup observation

The fixture had one readable file and one file denied by POSIX permissions. Backup exited 3 and created a snapshot containing the readable file. Both subsequent snapshot metadata and recursive node listing exited 0.

The snapshot and summary keys had no error, partial, incomplete, or exit indicator. The backup's stderr and exit code established incompleteness during this experiment; an application inspecting that repository later would not possess those observations automatically.

Positive presence can still be stated for a listed path, and a complete listing can establish absence from that snapshot. Neither result proves the entire original source run succeeded or explains why a path is absent. A successful-backup badge requires separate run evidence.

## Native evaluator feasibility

The Swift 6 prototype matched all 71 basic-match, 42 child-match, and 29 ordered-list static examples extracted from the pinned upstream file. Its reference URL and hash are recorded in the evidence.

This is a feasibility result. Malformed-pattern validation, Go-compatible Unicode/case behavior, property tests, large compressed corpus tests, traversal/options integration, bounded-complexity behavior and production error handling remain release gates. The 18 repository-policy cases exercise a separate Python model; they are not yet end-to-end Swift policy parity.

Primary implementation references are the [version-pinned matcher](https://github.com/restic/restic/blob/v0.19.1/internal/filter/filter.go), [option collection](https://github.com/restic/restic/blob/v0.19.1/internal/filter/exclude.go), [backup source handling](https://github.com/restic/restic/blob/v0.19.1/cmd/restic/cmd_backup.go), and [reference examples](https://github.com/restic/restic/blob/v0.19.1/internal/filter/filter_test.go). Adapted example attribution is retained in the harness notices.

## Decisions and remaining questions

The [bounded compatibility decision](../decisions/0004-restic-compatibility.md) proposes restic 0.19.1 as the initial measured baseline and native Swift evaluation as the working direction.

The full charter remains inconclusive because it still needs:

1. End-to-end Swift policy parity and the additional matcher validation above.
2. A real mounted-filesystem boundary and controlled cloud-provider fixture.
3. Explicit remote/backend and command-bearing transport validation.
4. Sanitized representative user definitions to choose wrapper-import requirements.
5. An expanded version matrix before declaring support beyond the measured binary.

No remote backend is declared verified by local policy parity. The next smallest independent experiments are the native evaluator/corpus integration and a selected real definition/backend profile; cloud/boundary fixtures can follow the filesystem access investigation.

## Specification amendments

Apply these findings to architecture.md, backup-auditing.md, domain-model.md, actions-and-safety.md and verification.md:

- Preserve case-sensitive/insensitive pattern groups and append-file ordering.
- Record explicit sources and source-list encoding/mode; do not ignore exclusion immunity.
- Separate listing completeness, lossless transport completion and original backup-run outcome.
- Bind cohort/mapping selection to current definition and mapping revisions.
- Compare snapshot timestamps as offset-aware instants, preserving precision and rejecting invalid/offset-less values.
- Bind command imports to an explicit working directory and reject unresolved shell expansion before eligibility.
- Require recursive scope for subtree absence and disclose unsupported/unmapped cases.
- Use literal pattern encoding and oracle checks; reject line-delimited export targets without a proven exact encoding.
- Require separate run evidence for claims that the original backup succeeded.
- Keep the production version/backend/import declaration open until its unmeasured gates are resolved.
