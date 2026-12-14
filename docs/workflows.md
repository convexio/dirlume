# Workflows and boundaries

A short tour of what each implemented workflow does and where it stops. Requirements are in the [product specification](product-spec.md); release status is in [implementation status](implementation-status.md).

## Workflows

- **Disk usage:** choose folders, browse the folder table and the synchronized folder map, change the byte measure, find the largest files, and filter by name, type, filesystem, size, classification or audited policy. Roots and hard links count once in unique totals. Partial, warning-bearing and interrupted scans stay marked; rescan before acting on stale evidence. See [scanning](scanning.md).
- **Classification:** bounded project contexts and cache roles explain ownership and regeneration uncertainty. Every result requires review before cleanup. See [recognition](recognition.md).
- **Duplicates:** find size candidates, sample data forks, then hash complete framed data and resource-fork content. Zero-byte files are excluded. Results are persisted. Choose an explicit retained copy before previewing the other copies. Different metadata and changed, unreadable or cloud items require review.
- **Backups:** import explicit definitions, versioned JSON, exclusion/source-list files or a restricted literal command. Nothing imported is executed. Policy evaluation is separate from inspecting a selected local repository. Select an exact host/source/tag cohort, mark important roots, edit freshness and copy requirements, record destination topology provenance, and assess every observed file. Backup auditing can be hidden in the app's settings. See [backup auditing](backup-auditing.md).
- **Spotlight:** after contextual analysis, a separate list shows recognized generated, dependency or cache trees with at least 1,000 measured unique files, ranked by file count. Dirlume opens System Settings → Spotlight → Search Privacy, copies the path or reveals it in Finder; you record your own confirmation, keep the folder searchable or dismiss the suggestion. Saved choices can be reviewed and reset. Exclusion status starts unknown, and your confirmation is never independently verified policy. Searchability, backup policy and cleanup stay separate. See [decision 0013](decisions/0013-spotlight-suggestions.md).
- **Actions:** review the exact manifest, retained copies, reversible stage, policy effects and recovery assumptions. Execution revalidates the reviewed version, captures exclusively on the same local volume, verifies the captured evidence, then uses the native Trash. Activity records individual outcomes and supports exclusive restoration. There is no permanent-delete command. See [actions and safety](actions-and-safety.md).
- **Reports:** stream complete generation reports as Markdown or versioned JSON with optional path redaction. Export restic exclusions separately, after inspecting policy effects and explicit-source immunity. Adoption stays external and unconfirmed until reimported and reassessed.

## Action capture limits

Native action capture supports local APFS/HFS+ regular files and directories outside packages and cloud scopes, without multiply linked files. Limits: 10,000 entries per reviewed target, 256 operations and 20,000 manifest entries per plan (16 MiB encoded). An initial unique-open guard and repeated evidence checks do not freeze live writers.

The journal stores each immutable plan once and binds compact operation outcomes to its digest. Schema-1 embedded journals remain readable. An interrupted capture of the reviewed object can regain a verified recovery identity; unresolved replacements remain held for manual inspection. Changed captures stay held. Interruption during the native Trash step can leave an unknown outcome. The app does not request root access or install a privileged helper.

## Restic compatibility

Matching follows restic 0.19.1 semantics with Go 1.27.1 / Unicode 17.0.0, separate case-sensitive and case-insensitive groups, and bounded execution through the bundled helper (`tools/restic-policy`, with the official matcher's [license and notice](../tools/restic-policy/NOTICE.md)). Repository inspection needs a user-selected restic 0.19.1 executable and an existing password-file reference, and supports the local filesystem backend only. Remote transports, executable overrides, wrapper configurations and unresolved source-glob expansion are not supported. See the [compatibility manifest](../App/compatibility.json).
