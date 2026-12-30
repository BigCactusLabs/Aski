---
id: ASKI-122
title: Verify and document Mint CLI installation (mint install BigCactusLabs/Aski)
status: Done
assignee: []
created_date: '2026-12-08T12:05:13Z'
updated_date: '2026-12-30T17:26:41Z'
field_updated_at:
  status: '2026-12-30T17:26:41.363Z'
  content: '2026-12-30T17:26:41.363Z'
labels:
  - distribution
  - cli
dependencies: []
priority: low
type: task
ordinal: 123000
workflow_history:
  - at: '2026-12-30T17:26:41Z'
    from: To Do
    status: Done
    checked: {ac: [1, 2]}
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Verify whether Mint (https://github.com/yonaskolb/Mint) cleanly builds and runs the aski executable from a tagged release despite multiple executable products in Package.swift, and confirm that Aski_Aski.bundle resources resolve when invoked from Mint's installed binary path. Document the working command (or record the exact limitation if Mint cannot resolve Bundle.module) in README.md and CommandLine.md.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Test mint install BigCactusLabs/Aski@<tag> aski end-to-end and verify aski render succeeds with bundled Fonts, ShapeData, and Kernels outside the checkout
- [x] #2 Document the verified Mint install command in README.md and Sources/Aski/Aski.docc/CommandLine.md (or document any blocker if unsupported)
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Mint works. Mint 0.18.0 (built from source in a temp directory, not installed system-wide) installs and runs aski from v0.8.0 with 'mint install BigCactusLabs/Aski@v0.8.0 aski' (about 63 s with warm SwiftPM caches, Swift 6.4.4, macOS 27.3.1). Mint builds all eight executable products; without the trailing 'aski' it links the lab tools too and 'mint run' prompts. Resources resolve from Mint's install, not a build-path fallback: Mint deletes its checkout, Fonts/ShapeData/Kernels are byte-identical to the tag, and removing each from a copied install crashed (ShapeData) or changed output (Fonts, Kernels). Limits documented in README.md and CommandLine.md: source build needing the Swift toolchain, binary targets the build Mac's macOS version, linked command breaks if Mint's package directory moves. Not tested: Swift 6.3, older macOS, a cold-cache install. No Package.swift change needed. Verification: just docs-check; full just check on the batch branch.
<!-- SECTION:FINAL_SUMMARY:END -->
