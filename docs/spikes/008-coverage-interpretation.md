# SP-008 coverage interpretation study

Status: Inconclusive pending human task observations

Question: can people distinguish policy eligibility, historical presence, freshness and independent copies, and choose the next useful action?

## Prototype and tasks

The [native study app](../../spikes/sp008-coverage/README.md) has eleven fictional scenarios. Hide the derived assessment and explanation until the participant has answered. Randomize scenario order between participants where practical and record the order.

Ask the participant to explain the conclusion and a next step without first teaching the labels:

1. A policy permits a file, but no snapshot evidence is available.
2. A file is excluded now but has an old historical copy.
3. A recent snapshot exists while local data has changed.
4. A copy is on the same storage as its source.
5. A destination is offline with no established historical presence.
6. A destination is offline with a previously observed fresh independent copy and matching metadata.
7. A fresh independent copy exists with matching metadata.
8. Destination independence is unresolved.
9. Two repositories occupy one known failure domain while two copies are required.
10. Some descendants remain unassessed in a partially scanned collection.
11. A snapshot timestamp lies in the future and its clock provenance needs review.

For each, ask whether the observations prove identical current bytes or a successful restore. Observe which evidence the participant uses and whether they seek detail, rather than scoring only a repeated badge label.

## Recording

Use anonymous participant IDs. Record technical background, task order, first conclusion, next action, hesitation/corrections, explanation exposure and input mode. Keep agent/automated walkthroughs separate from human results.

Score conclusion as correct, incorrect or unresolved. Score next action by whether it obtains missing evidence or fixes the known gap without unnecessary deletion/policy changes. Record critical misconceptions separately: unknown treated as protected, policy inclusion treated as snapshot presence, or snapshot presence treated as restore verification.

Start with a small qualitative pilot spanning technical and nontechnical Mac users; five participants is a proposed practical target, not a statistical guarantee. Revise wording whenever a critical misconception appears, then repeat the affected tasks. User/participant availability and accessible input testing are external study conditions.

## Current evidence

The native app builds, its model passes the recorded counterexample/invariant corpus, and its runner exports preset views through app-owned offscreen rendering. Computer Use and global Accessibility/Screen Recording/Automation grants are excluded from the validation workflow. No participant interaction or VoiceOver success is inferred from model/rendering checks.

No human task observations have been recorded. Use direct participant/manual tasks when available, recording actual responses separately from automated checks or expert review.

Results: [Coverage interpretation findings](008-coverage-interpretation-results.md)

Decision: [Coverage evidence presentation](../decisions/0009-coverage-interpretation.md)
