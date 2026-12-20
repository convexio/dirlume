# Workflows and boundaries

A short tour of what each implemented workflow does and where it stops. Requirements are in the [product specification](product-spec.md); release status is in [implementation status](implementation-status.md).

## Workflows

- **Disk usage:** choose folders, browse the folder table and the synchronized folder map, change the byte measure, find the largest files, and filter by name, type, filesystem, size, classification or audited policy. Roots and hard links count once in unique totals. Partial, warning-bearing and interrupted scans stay marked; rescan before acting on stale evidence. See [scanning](scanning.md).
- **Classification:** bounded project contexts and cache roles explain ownership and regeneration uncertainty. Every result requires review before cleanup. See [recognition](recognition.md).
- **Duplicates:** find size candidates, sample data forks, then hash complete framed data and resource-fork content. Zero-byte files are excluded. Results are persisted. Choose an explicit retained copy before previewing the other copies. Different metadata and changed, unreadable or cloud items require review.
- **Backups:** choose **Check Time Machine** to see configured destinations, the latest backup status and effective exclusions for entries in the current folder. Review item exclusion changes in the app. An eligible file may still be missing from a backup. See [Time Machine auditing](backup-auditing.md).
- **Spotlight:** after contextual analysis, a separate list shows recognized generated, dependency or cache trees with at least 1,000 measured unique files, ranked by file count. Dirlume opens System Settings → Spotlight → Search Privacy, copies the path or reveals it in Finder; you record your own confirmation, keep the folder searchable or dismiss the suggestion. Saved choices can be reviewed and reset. Exclusion status starts unknown, and your confirmation is never independently verified policy. Searchability, backup policy and cleanup stay separate. See [decision 0013](decisions/0013-spotlight-suggestions.md).
- **Actions:** review the exact manifest, retained copies, reversible stage, policy effects and recovery assumptions. Execution revalidates the reviewed version, captures exclusively on the same local volume, verifies the captured evidence, then uses the native Trash. Activity records individual outcomes and supports exclusive restoration. There is no permanent-delete command. See [actions and safety](actions-and-safety.md).
- **Reports:** stream complete generation reports as Markdown or versioned JSON with optional path redaction.

## Action capture limits

Native action capture supports local APFS/HFS+ regular files and directories outside packages and cloud scopes, without multiply linked files. Limits: 10,000 entries per reviewed target, 256 operations and 20,000 manifest entries per plan (16 MiB encoded). An initial unique-open guard and repeated evidence checks do not freeze live writers.

The journal stores each immutable plan once and binds compact operation outcomes to its digest. Schema-1 embedded journals remain readable. An interrupted capture of the reviewed object can regain a verified recovery identity; unresolved replacements remain held for manual inspection. Changed captures stay held. Interruption during the native Trash step can leave an unknown outcome. The app does not request root access or install a privileged helper.
