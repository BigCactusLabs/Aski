---
id: ASKI-117
title: >-
  Check whether concurrent createCGImage calls on the shared CIContext need
  serialising (macOS 15.4/15.5, iOS 18.4/18.5)
status: To Do
assignee: []
created_date: '2026-11-30T05:16:33Z'
labels:
  - spike
  - concurrency
  - rendering
dependencies: []
priority: low
ordinal: 118000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A hedged Apple DTS forum post (developer.apple.com/forums/thread/785954) suggests concurrent createCGImage calls on one CIContext may race on macOS 15.4/15.5 and iOS 18.4/18.5. No crash or data race has been observed in Aski. Decide from evidence whether the shared context's render calls should be serialised on those releases.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Aski's concurrent render paths that share one CIContext are listed with file and line
- [ ] #2 A stress test or Thread Sanitizer run on an affected OS release (or a recorded statement that none is available) shows whether concurrent createCGImage calls race or crash
- [ ] #3 The decision (serialise on affected releases, serialise always, or no change) is recorded with its evidence; any serialisation is measured against the existing benchmark budgets without loosening them
<!-- AC:END -->
