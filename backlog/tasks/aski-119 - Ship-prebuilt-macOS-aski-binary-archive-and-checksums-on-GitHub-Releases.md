---
id: ASKI-119
title: Ship prebuilt macOS aski binary archive and checksums on GitHub Releases
status: To Do
assignee: []
created_date: '2026-12-08T12:05:00Z'
labels:
  - distribution
  - cli
dependencies: []
priority: high
type: feature
ordinal: 120000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Package a release-built aski CLI binary together with its Aski_Aski.bundle resource bundle (Fonts, ShapeData, Kernels) into a versioned macOS archive with a SHA-256 checksum so macOS users can run aski without Xcode or a Swift 6.3+ toolchain. Include a reproducible packaging script/just recipe and an out-of-checkout smoke test, and document the release-attachment steps for v* tags. GitHub Release asset downloads will also provide a real CLI download counter.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Add a reproducible packaging script and just recipe that builds release aski and packages the binary alongside Aski_Aski.bundle into aski-<version>-macos-arm64.tar.gz plus a matching .sha256 file
- [ ] #2 Verify in an isolated temp directory outside the checkout that the extracted aski binary resolves Bundle.module resources (Fonts, ShapeData, Kernels) and renders both text and PNG output
- [ ] #3 Document the binary build, verification, and GitHub Release upload steps in the release checklist/docs
- [ ] #4 Attach the verified binary archive and .sha256 checksum to the next v* GitHub Release
<!-- AC:END -->
