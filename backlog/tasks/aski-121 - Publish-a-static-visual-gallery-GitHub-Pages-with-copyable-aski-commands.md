---
id: ASKI-121
title: Publish a static visual gallery (GitHub Pages) with copyable aski commands
status: To Do
assignee: []
created_date: '2026-12-08T12:05:13Z'
updated_date: '2026-12-20T15:24:30Z'
field_updated_at:
  labels: '2026-12-20T15:24:30.241Z'
labels:
  - distribution
dependencies: []
priority: medium
type: docs
ordinal: 122000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Build a lightweight static visual showcase (hosted via GitHub Pages or a dedicated gh-pages/docs site without bloating the SwiftPM git clone with heavy binary assets) displaying side-by-side before/after renders across Aski's marquee modes: Carina Nebula default, Unicode blocks, braille, duotone, tile/mosaic, and an animated reveal GIF. Pair each example with the exact copy-pasteable aski command and top-of-page install one-liner so visitors see visual payoff in seconds before installing.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Create a static gallery featuring 4-6 diverse renders (including default character art, blocks, braille, duotone, tiles, and an animated example) paired with exact reproducible aski CLI commands
- [ ] #2 Keep heavy gallery media off the main SwiftPM clone path (or budgeted tightly) so SwiftPM dependency checkouts stay fast
- [ ] #3 Publish the gallery URL and link it prominently from README.md and the GitHub repository homepage field
<!-- AC:END -->
