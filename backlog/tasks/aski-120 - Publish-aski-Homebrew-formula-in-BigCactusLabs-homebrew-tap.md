---
id: ASKI-120
title: Publish aski Homebrew formula in BigCactusLabs/homebrew-tap
status: To Do
assignee: []
created_date: '2026-12-08T12:05:13Z'
labels:
  - distribution
  - cli
dependencies:
  - ASKI-119
priority: high
type: feature
ordinal: 121000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Add Formula/aski.rb to BigCactusLabs/homebrew-tap backed by the prebuilt macOS GitHub Release archive from ASKI-119 so macOS users can install with brew install BigCactusLabs/tap/aski without Xcode or a Swift toolchain. Install the executable and Aski_Aski.bundle together (for example under libexec with a bin/aski wrapper or co-located bundle) so Bundle.module resolves reliably from Homebrew's prefix, and update Aski's user-facing install docs to lead with Homebrew.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Add Formula/aski.rb in BigCactusLabs/homebrew-tap pinning the versioned GitHub Release tarball URL, SHA-256, and macOS 15+ / arm64 constraints
- [ ] #2 Verify brew install BigCactusLabs/tap/aski and brew test aski pass on a clean machine state and render text + PNG output using bundled resources
- [ ] #3 Update README.md and Sources/Aski/Aski.docc/CommandLine.md to present brew install BigCactusLabs/tap/aski as the primary macOS CLI install route
<!-- AC:END -->
