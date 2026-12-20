---
id: ASKI-122
title: Verify and document Mint CLI installation (mint install BigCactusLabs/Aski)
status: To Do
assignee: []
created_date: '2026-12-08T12:05:13Z'
labels:
  - distribution
  - cli
dependencies: []
priority: low
type: task
ordinal: 123000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Verify whether Mint (https://github.com/yonaskolb/Mint) cleanly builds and runs the aski executable from a tagged release despite multiple executable products in Package.swift, and confirm that Aski_Aski.bundle resources resolve when invoked from Mint's installed binary path. Document the working command (or record the exact limitation if Mint cannot resolve Bundle.module) in README.md and CommandLine.md.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Test mint install BigCactusLabs/Aski@<tag> aski end-to-end and verify aski render succeeds with bundled Fonts, ShapeData, and Kernels outside the checkout
- [ ] #2 Document the verified Mint install command in README.md and Sources/Aski/Aski.docc/CommandLine.md (or document any blocker if unsupported)
<!-- AC:END -->
