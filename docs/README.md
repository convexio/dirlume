# Dirlume 1.0 implementation specification

Dirlume helps people understand disk usage, choose cleanup and backup-policy changes, and identify important data with inadequate backup coverage. Version 1.0 includes the complete disk explorer, contextual classification, duplicate finder, Time Machine and restic auditing, coverage explorer, recommendations, action previews, and exports.

The minimum deployment target is **macOS 27.0 Golden Gate**. Every ecosystem in the product scope belongs to 1.0. Implementation milestones divide the work; they do not define smaller public releases.

## Using and developing Dirlume

| Document | Purpose |
| --- | --- |
| [Scanning](scanning.md) | Collector, totals, warnings, recovery checkpoints, saved scans and storage |
| [Recognition](recognition.md) | Cache discovery, format signatures, tool-managed caches, inspection results and Homebrew preview |
| [Workflows](workflows.md) | What each workflow does, action capture limits and restic compatibility |
| [CLI reference](cli.md) | Every `dirlume-cli` command, option and exit status |
| [Development](development.md) | `verify.sh`, sanitizers, render fixtures, packaging, benchmarks and probes |

## Specification reading order

| Document | Purpose |
| --- | --- |
| [Implementation status](implementation-status.md) | Production code, local verification, compatibility and remaining release gates |
| [Product specification](product-spec.md) | Release scope, requirements, user journeys, and product boundaries |
| [Architecture](architecture.md) | Working implementation design, module responsibilities, and data flow |
| [Domain model](domain-model.md) | File identity, observations, backup evidence, and action state |
| [Classification rules](classification-rules.md) | Context detection, ecosystem coverage, rule contracts, and confidence |
| [Backup auditing](backup-auditing.md) | Time Machine, restic imports, snapshot evidence, and coverage assessment |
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

The product scope, macOS minimum, and spec-first workflow are the baseline established on 2026-10-27. Detailed contracts are an initial specification for refinement. Swift is the implementation direction; database, rendering, filesystem, helper, and adapter choices remain working designs until their decision gates are resolved.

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

All eight planned spikes have [investigation results](spikes/investigation-results.md), reproducible probes and bounded decisions. Measured contracts are incorporated into the specifications. Full platform/provider/conformance, visible accessibility and human-study gates remain explicit; local evidence does not replace full application acceptance.
