---
id: ASKI-124
title: Follow-ups from the ASKI-118 fallback copy reviews
status: Done
assignee: []
created_date: '2026-12-30T17:57:43Z'
updated_date: '2026-12-30T19:19:45Z'
field_updated_at:
  status: '2026-12-30T19:19:45.863Z'
  content: '2026-12-30T19:19:45.863Z'
labels:
  - rendering
  - masking
dependencies:
  - ASKI-118
references:
  - Sources/Aski/Renderers/OwnedFallbackImage.swift
  - Tests/AskiTests/FallbackImageLockTests.swift
priority: low
type: enhancement
ordinal: 125000
workflow_history:
  - at: '2026-12-30T17:57:43Z'
    status: To Do
  - at: '2026-12-30T19:19:45Z'
    from: To Do
    status: Done
    checked: {ac: [1, 2, 3, 4, 5]}
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Advisory findings from the third independent review of ASKI-118 (2026-12-30), none blocking. (1) The mask-ground branch of renderImage copies the .originalImage fallback even when a hard mask covers every cell, so the copy cannot contribute a pixel; it costs peak memory, and a failed allocation returns the 1x1 image. (2) Indexed images (palette PNG, GIF frames) take the output-sized redraw and can differ when enlarged; an exact palette copy may be possible. (3) FallbackImageLockTests encodes its HEIC fixtures at test time, so the 10-bit case depends on the host encoder. (4) The lock probe uses a five-second timeout on the process-wide lock, which an unrelated long render in another suite could trip. (5) OwnedBitmapImage.providerCopy reads the whole data provider even when the image uses a small part of it (shared with ASKI-115).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Mask-ground renders with a fully covered hard mask skip fallback preparation, or the cost is measured and accepted
- [x] #2 Indexed fallbacks either keep direct-draw pixels or the difference is recorded as accepted
- [x] #3 HEIC parity tests use pre-encoded fixtures and assert the decoded layout
- [x] #4 The lock probe cannot fail from another suite's render
- [x] #5 providerCopy is bounded to the image's bytes, or the whole-provider read is recorded as accepted
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-30: implemented by a worker, reviewed once by Codex (gpt-6.2-astra, xhigh), one repair round.
AC1: renderImage with a mask ground colour skips fallback preparation and the inactive overlay when a non-transparent fallback exists, the mask is hard-edged and no cell has coverage below 1. A 1,728-render before/after comparison shows 0 differences.
AC2: 8-bit indexed RGB fallbacks are copied byte for byte when ImageIO decoded them (opaque palette PNG) or their rows have no padding; parity with a direct draw is 0, including indices past the end of a short palette. Other indexed images (padded rows, crops of ImageIO images, 1-, 2- and 4-bit) keep the output-sized redraw; that difference is accepted. GIF frames and palette PNGs with transparency decode to RGBA on macOS 27.3.1 and were already exact.
AC3: two stored HEIC inputs under Tests/AskiTests/Goldens; the tests assert the decoded layouts.
AC4: debug builds record the lock holder's thread id; the tests compare it with the rendering thread and use no timeout. A mutation that prepares under the lock fails all 20 lock cases. The lock tests exist only in debug builds.
AC5: the whole-provider read is accepted. CGDataProvider has no public ranged read. A row-bounded read through a one-row-taller image cropped back was built and removed: review showed a pointer-backed provider stays retained whole (200x100 RGBA over an 8 MB getBytePointer provider), and the method depends on undocumented Core Graphics behaviour on the default path.
Also corrected in the Rendering guide: an enlarged crop on the copy route already differed from a direct draw (up to 6 of 255 for random RGB pixels).
Checks at c0fdc8d: just check exit 0 (1,610 core, 191 media, 2 sentinel tests, DocC); benchmark baseline check --check-absolute EQUAL, no threshold changed; no golden re-recorded.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Four follow-ups implemented (mask-ground skip, exact copy for 8-bit indexed fallbacks, stored HEIC test inputs, lock tests that identify the holder); the whole-provider read in providerCopy is recorded as accepted after a bounded read was tried and removed.
<!-- SECTION:FINAL_SUMMARY:END -->
