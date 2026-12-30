---
id: ASKI-124
title: Follow-ups from the ASKI-118 fallback copy reviews
status: To Do
assignee: []
created_date: '2026-12-30T17:57:43Z'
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
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Advisory findings from the third independent review of ASKI-118 (2026-12-30), none blocking. (1) The mask-ground branch of renderImage copies the .originalImage fallback even when a hard mask covers every cell, so the copy cannot contribute a pixel; it costs peak memory, and a failed allocation returns the 1x1 image. (2) Indexed images (palette PNG, GIF frames) take the output-sized redraw and can differ when enlarged; an exact palette copy may be possible. (3) FallbackImageLockTests encodes its HEIC fixtures at test time, so the 10-bit case depends on the host encoder. (4) The lock probe uses a five-second timeout on the process-wide lock, which an unrelated long render in another suite could trip. (5) OwnedBitmapImage.providerCopy reads the whole data provider even when the image uses a small part of it (shared with ASKI-115).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Mask-ground renders with a fully covered hard mask skip fallback preparation, or the cost is measured and accepted
- [ ] #2 Indexed fallbacks either keep direct-draw pixels or the difference is recorded as accepted
- [ ] #3 HEIC parity tests use pre-encoded fixtures and assert the decoded layout
- [ ] #4 The lock probe cannot fail from another suite's render
- [ ] #5 providerCopy is bounded to the image's bytes, or the whole-provider read is recorded as accepted
<!-- AC:END -->
