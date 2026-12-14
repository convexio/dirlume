# Dirlume platform and release scope

Status: Accepted

Date: 2026-10-27

## Context

Dirlume is a macOS disk-analysis, cleanup-intelligence, and backup-policy auditing application. The product scope includes contextual developer-artifact recognition and application-cache recognition, exact duplicates, Time Machine/restic audits, independent coverage indicators, recommendations, action previews, and exports.

## Decision

- Set the minimum deployment target to macOS 27.0 Golden Gate.
- Include every listed feature and ecosystem in version 1.0.
- Use implementation milestones to order work within 1.0, without assigning ecosystem expansion to a later public release.
- Develop spec-first: define contracts and acceptance examples, investigate risky assumptions through bounded spikes, incorporate findings, and then implement against the refined specification.
- Use Dirlume as the product name.

The platform version is supported by [Apple's Golden Gate compatibility documentation](https://support.apple.com/en-us/127255).

## Consequences

The working build targets Apple silicon and can use macOS 27 APIs without compatibility paths for older releases. Swift 6 is the implementation direction.

Access/helper behavior, persistence/rendering choices, concrete application-cache coverage, and restic compatibility require explicit evidence-backed decisions. The higher minimum OS does not by itself establish filesystem access or Time Machine capabilities.
