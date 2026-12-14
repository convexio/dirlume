# Coverage interpretation investigation findings

Status: Inconclusive for human comprehension and visible accessibility

Date: 2026-10-27

## Built and checked

The [native prototype](../../spikes/sp008-coverage/README.md) builds successfully and [retains 446 automated controls](../../spikes/sp008-coverage/evidence/results.json) over eleven authored scenarios and combinations of policy, presence, current comparison, age and independence. The runner also exports two app-owned views, with source and artifact hashes binding the model, builder, Swift view and rendered output.

The controls check explicit expected scenarios and invariants: a meet result needs known current/recent independent evidence; repeating the same known failure domain cannot satisfy two copies; an extra unknown candidate does not erase an established qualifying copy; and no configured requirement yields notAssessed.

These are semantic/model checks, not 446 users or a production coverage engine. The source model is an experiment to expose contracts and labels.

## Design findings

- Offline reachability is distinct from evidence age/presence. An already observed recent copy is not erased merely because its destination is unplugged; offline with no evidence remains unknown.
- Two repository definitions on one known destination failure domain count as one independent copy.
- A partial-root assessment cannot inherit a whole-root meet result from assessed children.
- Current policy, snapshot evidence, current-file comparison, age, independence and reachability need distinct text.
- Display restore verification as Not tested. A metadata match and snapshot presence do not imply identical current bytes or restorability.
- Future timestamps need clock/provenance review; a negative age cannot automatically satisfy freshness.
- Use Evidence meets your settings rather than an unconditional Protected badge. Keep the actual requirement and reasons adjacent.

These are evidence-model consequences and expert design judgments, not observed human comprehension rates. The human-centered-design workflow was used to prepare realistic tasks and separate feedback from outcome evidence.

## Owned-view rendering

The runner renders unknown-evidence and recent-independent-copy presets through SwiftUI ImageRenderer using the same evidence/assessment components as the native app. It exports [unknown evidence](../../spikes/sp008-coverage/evidence/previews/eligible-no-evidence.png), [recent independent evidence](../../spikes/sp008-coverage/evidence/previews/recent-independent.png) and a method/size record. Navigation and native controls are outside this component-rendering scope.

The first NSHostingView bitmap attempt missed layer-backed detail content during visual inspection. It was replaced rather than accepted from dimensions/hash checks alone. Retained output uses the shared SwiftUI components, without desktop capture or external application control.

Computer Use and global Accessibility, Screen Recording or Automation grants are excluded from this workflow. Earlier permission-based attempts supplied no usable evidence and are retired, rather than retained as a prerequisite.

## Interaction validation limits

Owned-view rendering establishes only the captured preset layout. Keyboard focus/task behavior, visible input-to-display timing, VoiceOver and human comprehension still need app-internal task measurements or direct manual/participant observations. No global permission grant is needed to continue the automated workflow.

No human task response is recorded in the evidence. The [protocol](008-coverage-interpretation.md) and built artifact support direct participant/manual review; rendered output cannot become a human usability result.

## Specification changes

Keep destination reachability separate from historical evidence, deduplicate known independence domains, preserve incomplete-root state, expose restore verification independently, and use qualified assessment wording. Final labels, setup defaults and accessibility acceptance remain gated by participant/visible interaction observations.
