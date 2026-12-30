---
id: ASKI-119
title: Ship prebuilt macOS aski binary archive and checksums on GitHub Releases
status: To Do
assignee: []
created_date: '2026-12-08T12:05:00Z'
updated_date: '2026-12-30T17:26:41Z'
field_updated_at:
  content: '2026-12-30T17:26:41.287Z'
labels:
  - distribution
  - cli
dependencies: []
priority: high
type: feature
ordinal: 120000
workflow_history:
  - at: '2026-12-30T17:26:41Z'
    checked: {ac: [1, 2, 3]}
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Package a release-built aski CLI binary together with its Aski_Aski.bundle resource bundle (Fonts, ShapeData, Kernels) into a versioned macOS archive with a SHA-256 checksum so macOS users can run aski without Xcode or a Swift 6.3+ toolchain. Include a reproducible packaging script/just recipe and an out-of-checkout smoke test, and document the release-attachment steps for v* tags. GitHub Release asset downloads will also provide a real CLI download counter.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Add a reproducible packaging script and just recipe that builds release aski and packages the binary alongside Aski_Aski.bundle into aski-<version>-macos-arm64.tar.gz plus a matching .sha256 file
- [x] #2 Verify in an isolated temp directory outside the checkout that the extracted aski binary resolves Bundle.module resources (Fonts, ShapeData, Kernels) and renders both text and PNG output
- [x] #3 Document the binary build, verification, and GitHub Release upload steps in the release checklist/docs
- [ ] #4 Attach the verified binary archive and .sha256 checksum to the next v* GitHub Release
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-30: AC#1-#3 closed on branch batch/2026-12-30-distribution. Scripts/package-cli.sh gained --version X.Y.Z (just package-cli <dir> X.Y.Z; ASKI_PACKAGE_VERSION with make): the archive is aski-X.Y.Z-macos-arm64.tar.gz, refused unless tag vX.Y.Z points at the packaged commit (checked before and after the build). <archive>.sha256 replaces SHA256SUMS for both the versioned and commit-stem forms (deliberate output break, in CHANGELOG). docs/guides/distribution.md has a release checklist (build, verify, upload). Evidence: just test-infra 193 tests OK (1 expected failure, unrelated); real versioned build of commit f0ee2c8 in a throwaway clone tagged v0.0.1 produced aski-0.0.1-macos-arm64.tar.gz, shasum -c OK, and the archive extracted outside the checkout rendered text and PNG. Version strings are three plain numbers; pre-release suffixes are rejected because no release tag has one. AC#4 stays open until the next v* release: follow the release checklist, including the second-Mac test and the still-open signing/notarization decision.
<!-- SECTION:NOTES:END -->
