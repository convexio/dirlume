# Dirlume 1.0 implementation specification

Dirlume helps you explore disk usage, recognize caches, find exact duplicates, review Spotlight suggestions and manage Time Machine exclusions. You can preview cleanup plans and export reports.

The minimum deployment target is **macOS 15.0**. See [development](development.md) for build and verification requirements.

## Using and developing Dirlume

| Document | Purpose |
| --- | --- |
| [Scanning](scanning.md) | Collector, totals, warnings, recovery checkpoints, saved scans and storage |
| [Recognition](recognition.md) | Cache discovery, format signatures, tool-managed caches, inspection results and Homebrew preview |
| [Workflows](workflows.md) | What each workflow does and how action capture is limited |
| [CLI reference](cli.md) | Every `dirlume-cli` command, option and exit status |
| [Development](development.md) | `verify.sh`, sanitizers, render fixtures, packaging, benchmarks and probes |

## Specification reading order

| Document | Purpose |
| --- | --- |
| [Implementation status](implementation-status.md) | Dated implementation evidence and release gates |
| [Product specification](product-spec.md) | Release scope, requirements, user journeys, and product boundaries |
| [Architecture](architecture.md) | Working implementation design, module responsibilities, and data flow |
| [Domain model](domain-model.md) | File identity, observations, backup evidence, and action state |
| [Classification rules](classification-rules.md) | Context detection, ecosystem coverage, rule contracts, and confidence |
| [Backup auditing](backup-auditing.md) | Time Machine exclusions, status and verification |
| [Actions and safety](actions-and-safety.md) | Plan previews, mutation contracts, revalidation, and recovery |
| [Verification](verification.md) | Acceptance scenarios, traceability, performance, and release gates |
| [Delivery plan](delivery-plan.md) | Dependencies and implementation slices for the complete 1.0 release |
| [Decisions](decisions/README.md) | Accepted decisions and unresolved design choices |
| [Sources](sources.md) | Primary references and the claims they support |

## Archived evidence

These are historical records kept for traceability. They are not maintained alongside the code, and their prototypes are not linked into the app.

- [Spikes](spikes/README.md) in `docs/spikes/`, [first-wave findings](spikes/first-wave-results.md) and [all investigation results](spikes/investigation-results.md): questions, experiments and results from SP-001 to SP-008.
- `spikes/` at the repository root: the spike prototypes and probes ([index](../spikes/README.md)).
- [Implementation evidence](implementation-evidence/README.md): verification manifests and measurements from each implementation phase.

## Specification status

The original specifications include historical design work. For current behavior, see [workflows](workflows.md) and the [CLI reference](cli.md). Restic policy, repository inspection and backup coverage belong to `convexio/seponio`.

Normative language:

- **Must** is a required behavior or invariant for 1.0.
- **Should** is the preferred design; a deviation needs a recorded reason.
- **May** describes an optional implementation choice.
- **Open** identifies a decision that needs evidence or product input.

Requirement IDs are stable. Amend a requirement in place and record the reason; do not silently reuse its ID for a different behavior. Acceptance scenario IDs in the verification document provide traceability.

## Spec-first workflow

1. Define the user-visible behavior, data semantics, failure states, and acceptance examples for a slice.
2. Identify assumptions that could invalidate the design. Select a bounded spike when evidence is needed.
3. Run the spike against disposable fixtures and record its environment, observations, and limitations.
4. Update the affected specifications, acceptance examples, and decisions from the findings.
5. Implement the slice against the refined contracts and verify its acceptance scenarios.
6. Keep implementation changes and their corresponding specification changes together.

A spike is complete when it answers its stated question or records an actionable inconclusive result. A prototype alone is not completion. Spike code is experimental until deliberately adapted to the production contracts.

Development and investigation validation must not depend on Computer Use or global Accessibility, Screen Recording or Automation grants. Use self-contained harnesses, app-internal instrumentation and owned-view rendering. Human comprehension and assistive-technology tasks use direct participant/manual review with separately recorded evidence.

All eight planned spikes have [investigation results](spikes/investigation-results.md). The [harness index](../spikes/README.md) lists the remaining probes. Measured contracts are incorporated into the specifications. Full platform/provider/conformance, visible accessibility and human-study gates remain explicit; local evidence does not replace full application acceptance.
