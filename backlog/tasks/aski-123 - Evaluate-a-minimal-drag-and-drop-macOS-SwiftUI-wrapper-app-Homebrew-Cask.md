---
id: ASKI-123
title: Evaluate a minimal drag-and-drop macOS SwiftUI wrapper app (Homebrew Cask)
status: To Do
assignee: []
created_date: '2026-12-08T12:05:13Z'
labels:
  - distribution
  - macos
dependencies: []
priority: low
type: spike
ordinal: 124000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Scope whether wrapping the Aski library in a minimal native macOS SwiftUI app (drag-and-drop image, pick charset/palette/columns, preview live, export PNG/text) distributed as a GitHub Release DMG/ZIP + Homebrew Cask is worth the signing, notarization, and maintenance overhead to reach non-CLI macOS users. Keep any app target decoupled from the core SwiftPM library dependencies.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Document required signing/notarization workflow, minimal UI scope, and packaging plan (GitHub Release + Homebrew Cask in BigCactusLabs/homebrew-tap)
- [ ] #2 Confirm the wrapper keeps the core Aski library dependency-free and does not bloat SwiftPM consumer clones
- [ ] #3 Record a clear build-vs-defer recommendation in task notes
<!-- AC:END -->
