---
id: ASKI-118
title: >-
  Draw .originalImage mask fallbacks from an owned bitmap so deferred image work
  does not run under the raster lock
status: Done
assignee: []
created_date: '2026-12-07T15:33:02Z'
updated_date: '2026-12-30T17:58:05Z'
field_updated_at:
  status: '2026-12-30T17:57:43.436Z'
  content: '2026-12-30T17:58:05.712Z'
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
workflow_history:
  - at: '2026-12-30T17:57:43Z'
    from: To Do
    status: Done
    checked: {ac: [1, 2, 3, 4]}
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The image renderer and the tile renderer draw a caller-supplied .originalImage mask fallback once per masked cell while RasterDrawLock is held (ImageRenderer.swift drawMaskFallbackOverlay, reached from the locked regions of renderImage and the mask-ground branch; TileGrid+Rendering.swift drawTileFallbackOverlay). Work the image defers to draw time therefore runs under the process-wide lock: a first ImageIO decode, a deferred Core Image render, or a data-provider callback. Other Aski renders wait for it, and a provider callback that renders through Aski would re-enter the non-recursive lock and trap. ASKI-112 documented this as a limit in the Rendering guide and did not change the path, because copying the image first changes a rendering path that has goldens. Found by the independent review of ASKI-112 (finding R112-1), not reproduced.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A test with a data-provider-backed CGImage as the .originalImage fallback shows the provider is not called while the raster lock is held, on the image and tile render paths
- [x] #2 Single-threaded output for the fallback goldens is byte-identical, or any changed golden ships with the no-harm census the hard rules require
- [x] #3 The copy cost is measured on a photo-sized fallback and the benchmark budgets pass without loosening
- [x] #4 The Rendering guide concurrency section is updated to match the new behaviour
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-30: implemented by a worker in three commits and reviewed three times by Codex (gpt-6.2-astra, xhigh). Review 1 found packed-gray, attached-mask, cropped-stencil, interpolation and JPEG-fit defects in a byte-copy-everything design; the design became an allowlist copy plus one Core Graphics draw at output size. Review 2 found that a stencil painted with a translucent colour during preparation, outside the lock, corrupts concurrent renders (894 and 1,612 mismatches in 3,584 renders reproduced here); stencil coverage is now drawn opaque outside the lock and coloured under it (0 in 7,168). Review 3 found no correctness defect; its advisories are in ASKI-124.
Checks at 1e0501e: just check exit 0 (1,605 core, 191 media, 2 sentinel tests, DocC); just bench capture complete; benchmark baseline check --check-absolute EQUAL with no threshold changed; ASKI-94 parity export 1,162 files, 0 differences against 2156187; no golden re-recorded.
Copy cost, 12 MP fallback, debug build: plain RGBA 0.2 to 0.4 ms slower than base; undecoded JPEG 18 to 35 ms against 135 to 1,017 ms; HEIC 67 to 89 ms against 900 to 2,432 ms.
Output change without a golden: enlarged stencil, masked, colour-keyed, indexed, packed-gray, decode-array, 16-bit big-endian and float fallbacks differ from the old per-cell draw (largest measured 63 of 255 on random 1-bit noise). Documented in the Rendering guide and CHANGELOG.
Concurrency evidence is from one Mac on macOS 27.3.1; indexed, packed-gray and float fallbacks were not in the concurrent runs.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The image and tile renderers copy an .originalImage mask fallback into Aski-owned memory once per render before RasterDrawLock is taken, and the locked step draws only that copy. Common 8-, 10- and 16-bit layouts are copied byte for byte and keep their pixels; other layouts are drawn once at output size, and stencil colour is applied under the lock. Applies to synchronous renderImage calls without composition, lighting or effects; Core Image renders already read the fallback outside the lock.
<!-- SECTION:FINAL_SUMMARY:END -->
