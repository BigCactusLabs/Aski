---
id: ASKI-118
title: >-
  Draw .originalImage mask fallbacks from an owned bitmap so deferred image work
  does not run under the raster lock
status: To Do
assignee: []
created_date: '2026-12-07T15:33:02Z'
updated_date: '2026-12-20T15:24:30Z'
field_updated_at:
  content: '2026-12-20T15:24:30.105Z'
labels:
  - concurrency
  - rendering
  - masking
dependencies: []
references:
  - Sources/Aski/Renderers/ImageRenderer.swift
  - Sources/Aski/Tiles/TileGrid+Rendering.swift
  - docs/Research/2026-12-07-aski112-mask-snapshot-flake-diagnosis.md
priority: low
type: bug
ordinal: 119000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The image renderer and the tile renderer draw a caller-supplied .originalImage mask fallback once per masked cell while RasterDrawLock is held (ImageRenderer.swift drawMaskFallbackOverlay, reached from the locked regions of renderImage and the mask-ground branch; TileGrid+Rendering.swift drawTileFallbackOverlay). Work the image defers to draw time therefore runs under the process-wide lock: a first ImageIO decode, a deferred Core Image render, or a data-provider callback. Other Aski renders wait for it, and a provider callback that renders through Aski would re-enter the non-recursive lock and trap. ASKI-112 documented this as a limit in the Rendering guide and did not change the path, because copying the image first changes a rendering path that has goldens. Found by the independent review of ASKI-112 (finding R112-1), not reproduced.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A test with a data-provider-backed CGImage as the .originalImage fallback shows the provider is not called while the raster lock is held, on the image and tile render paths
- [ ] #2 Single-threaded output for the fallback goldens is byte-identical, or any changed golden ships with the no-harm census the hard rules require
- [ ] #3 The copy cost is measured on a photo-sized fallback and the benchmark budgets pass without loosening
- [ ] #4 The Rendering guide concurrency section is updated to match the new behaviour
<!-- AC:END -->
