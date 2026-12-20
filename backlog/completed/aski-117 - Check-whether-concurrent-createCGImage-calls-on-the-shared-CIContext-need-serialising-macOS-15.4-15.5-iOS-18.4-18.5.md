---
id: ASKI-117
title: >-
  Check whether concurrent createCGImage calls on the shared CIContext need
  serialising (macOS 15.4/15.5, iOS 18.4/18.5)
status: Done
assignee: []
created_date: '2026-11-30T05:16:33Z'
updated_date: '2026-12-07T15:33:03Z'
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
- [x] #1 Aski's concurrent render paths that share one CIContext are listed with file and line
- [x] #2 A stress test or Thread Sanitizer run on an affected OS release (or a recorded statement that none is available) shows whether concurrent createCGImage calls race or crash
- [x] #3 The decision (serialise on affected releases, serialise always, or no change) is recorded with its evidence; any serialisation is measured against the existing benchmark budgets without loosening them
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-07 run 1: note docs/Research/2026-12-07-aski117-cicontext-concurrent-render.md and opt-in probe Tests/AskiTests/SharedCIContextStressTests.swift (ASKI117_STRESS_ROUNDS). No affected release available (macOS 27.2.1 host; iOS 27.0/27.2 simulator runtimes only). Concurrent createCGImage on the shared context: 0 byte mismatches in 18,000 debug and 18,000 release renders, no TSan report. Recommendation: no change. Separate finding: concurrent Core Graphics glyph/mask rasters differ from the serial reference (plain renderer 4,677/9,000 debug, 8,193/9,000 release), matching forum thread 851778; pointer to ASKI-112.

2026-12-07 decision (lead): no change to the shared CIContext. Limit: no affected release (macOS 15.4-15.6, iOS 18.4-18.6) was tested, so they are not cleared; revisit only on a crash report or affected-release stress failure. Probe's Core Graphics concurrent-phase expectations are intermittent known issues pointing to ASKI-112.

2026-12-07 update (lead): ASKI-112 landed in the same batch and serialises the Core Graphics raster loops behind RasterDrawLock. The Core Graphics concurrent-phase expectations in SharedCIContextStressTests are therefore strict now, no longer known issues; the probe ran clean in debug and release after the fix. The shared-CIContext decision above is unchanged.
<!-- SECTION:NOTES:END -->
