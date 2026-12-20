---
id: ASKI-115
title: >-
  Same ImageIO-backed input renders differently once about 256 Core Image reads
  are alive in a process
status: Done
assignee: []
created_date: '2026-11-25T19:02:28Z'
updated_date: '2026-11-30T05:16:32Z'
labels:
  - rendering
  - determinism
  - core-image
dependencies: []
references:
  - Scripts/research/aski112-2026-11-25/README.md
priority: medium
ordinal: 116000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the ASKI-112 investigation on 2026-11-25 (Scripts/research/aski112-2026-11-25/, ASKI-112 notes). Aski hands caller-supplied CGImages to Core Image with CIImage(cgImage:). For a lazily decoded ImageIO image (JPEG confirmed; HEIC untested), Core Image reads the image through its own decode until about 256 such reads are alive in one process. After that, new reads get a software decode, and the same input renders differently across the whole image: 86,477 of 386,946 bytes differ, up to 22 levels, on the 288x336 MaskSnapshotTests background. The state is process-global (a new CIContext switches at the same point), and bitmap-backed images never switch. Reads released one at a time did not switch in 300 iterations, so the trigger is many live reads. A long-running app that keeps CIImages or renders alive, such as a gallery or batch export, can change output mid-session. The pre-switch output, which the committed mask-ground goldens record, also matches no bitmap-backed render, so the Core Image background and the converter (Core Graphics/vImage) can read different pixels from the same file.

Unverified hypothesis: if the pre-switch path is a hardware decoder, its output may differ by device or host, which would bear on ASKI-78's host-dependent goldens.

Affected entry points (caller-supplied images reaching CIImage(cgImage:)): Sources/Aski/Effects/Internal/BackgroundResolver.swift:20 (.original) and :22 (.blurred), reached from renderImage/renderCIImage composition backgrounds, TileGrid effects, AskiRenderEngine, and MaskFallback.originalImage through Sources/Aski/Masking/MaskFallbackImageFactory.swift:27-28 and :50-51. To check: Sources/Aski/Masking/CoverageImageBuilder.swift:20 (only if a caller's mask reaches it unconverted) and Sources/Aski/Video/ASCIIVideoDecoder.swift:334 (AVFoundation frames, probably not ImageIO-lazy). Not affected: Aski's own bitmaps and the conversion path.

Fix options (ASKI-112 r2 report): materialize caller images into an owned bitmap before Core Image, costing width x height x 4 bytes per source per render (5 MB for the 975x1280 corpus JPEG, about 48 MB for 12 MP) plus a decode and copy; or a test-only decode, which leaves the product defect. Either moves MaskSnapshotTests docc-mask-ground-before/after and the DocC images mask-ground-before.png and mask-ground-after.png. FrozenRenderReference renders without a Core Image background and is not expected to move (unverified).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A regression test (autoreleasepool per iteration, footprint guard) renders one ImageIO-backed JPEG source before and after holding at least 256 live Core Image reads and requires identical bytes
- [x] #2 Every entry point that hands caller-supplied CGImages to CIImage(cgImage:) gives the same output for an ImageIO-backed input regardless of process state, and the canonical decode is chosen and documented (recommended: the decode Core Graphics and the converter already read, so the background and glyph colours come from the same pixels)
- [x] #3 Moved goldens are listed, re-recorded only with owner approval and explained in CHANGELOG; the frozen-reference no-harm census runs if any FrozenRenderReference golden moves
- [x] #4 Per-render time and peak memory are measured on the 975x1280 corpus JPEG and on a 12 MP JPEG and recorded with the decision; no benchmark threshold is loosened
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-25: the owner chose the production fix (materialize caller-supplied images into an owned bitmap before Core Image) over a test-only decode, and approved re-recording the goldens it moves: MaskSnapshotTests docc-mask-ground-before and docc-mask-ground-after and the DocC images mask-ground-before.png and mask-ground-after.png. Any other golden that moves needs a fresh ruling, and a FrozenRenderReference golden also needs the no-harm census.

2026-11-25 progress (paused at the owner's request): implementation started on branch fix/aski-115-imageio-decode, based on the batch branch. Lead ruling: materialize inside BackgroundResolver.resolve, which covers both the composition background and the mask fallback without touching files that open PR #36 changes. A render that uses one image for both decodes it twice; AC4 measures that on a 12 MP input, and sharing one bitmap per render is a possible follow-up once PR #36 merges. The red regression test was drafted but not compiled or committed; no source change yet. No AC checked. Probe limit from the other session's PR #36 work: concurrent renders above about 150 per process can stall in Apple's attributed-string code (cause unconfirmed), so keep bursts at or below 150 and keep a timer-polled footprint abort.

2026-11-30: fix implemented on branch fix/aski-115-imageio-decode. BackgroundResolver.resolve now passes each caller image through a new internal helper, OwnedBitmapImage.materialize (Sources/Aski/Effects/Internal/OwnedBitmapImage.swift), before CIImage(cgImage:). The helper copies the bytes the image's data provider exposes into a CGImage Aski owns, with the image's own width, height, bits per component and pixel, row bytes, color space, bitmap info, decode array, interpolation and intent. Canonical decode: the one Core Graphics exposes through the data provider (for an ImageIO image, its default decode), which the converter also reads. Entry points covered: Background.original and .blurred (BackgroundResolver), and MaskFallback.originalImage for ASCII and tile grids (MaskFallbackImageFactory calls the same resolve). The other CIImage(cgImage:) sites take Aski-owned bitmaps (CellRasterBuilder, ImageRenderer mask blend, StockCIEffectKernel noise, CoverageImageBuilder coverage) or AVFoundation frames already rendered through a CIContext (ASCIIVideoDecoder reorient); no public API takes a caller CIImage. Regression test: Tests/AskiTests/ImageIODecodeStabilityTests.swift renders a generated 64x85 JPEG through the four paths before and after holding 300 live Core Image reads; without the fix 2,454 to 5,448 of 16,384 bytes changed per path, with it none; about 0.3 s and under 200 MB footprint. A second test checks that a 16-bit Display P3 PNG and a 32-bit float extended-range TIFF keep their layout and bytes. AC4 (M5 Max, 120 columns, Courier Prime 8, 576x682 output, .original fill background, warm median of 5 renders, lifetime peak footprint; before -> after): 975x1280 corpus JPEG 12.6 -> 12.0 ms, 166 -> 180 MB; 12 MP (3072x4032) JPEG 18.3 -> 17.3 ms, 272 -> 395 MB; 12 MP as background and mask fallback 22.2 -> 21.7 ms, 291 -> 535 MB (decoded twice, the known cost; sharing one copy per render is a follow-up). Peak did not grow between 2 and 12 renders. Moved goldens (re-recorded under the 2026-11-25 approval): MaskSnapshotTests docc-mask-ground-before (69,583 of 96,768 pixels, max 21) and docc-mask-ground-after (49,865 pixels, max 20), and the identical DocC images mask-ground-before.png and mask-ground-after.png. No other snapshot or FrozenRenderReference golden moved.

2026-11-30 (repair round 1, brief r3): review of f85a7ec found three defects, each reproduced before the fix. (1) A mask attached with masking(_:) or copy(maskingColorComponents:) was lost because the copy holds only the data-provider color samples (probe alpha sum 424,436 -> 1,387,200; maskedImageIOBackgroundKeepsTransparency failed at f85a7ec). (2) Content headroom was lost: a CGImage(headroom: 2.4) bitmap came back 0, and gain-map JPEG/HEIC decoded with kCGImageSourceDecodeToHDR came back 4.93 instead of 2.4, which changed a headroom tone map by 608 and 12,256 bytes. (3) Every image was copied, including bitmaps that never had the defect. Fix: OwnedBitmapImage.materialize now copies only images ImageIO created (utType non-nil), builds the copy with CGImage(headroom:) when the plain initializer would change headroom or the tone-map flag, and returns the original when the copy's alpha-only Core Graphics coverage differs from the original's (an attached mask; CGImage exposes no mask getter). Discriminator evidence: utType is non-nil for CGImageSourceCreateImageAtIndex images (JPEG, PNG, TIFF, EXR, HEIC, gain-map HDR decodes) and stays through masking(_:), copy(maskingColorComponents:) and copy(colorSpace:); it is nil for bitmap-context, data-provider, thumbnail, cropped and CGImage(headroom:) images. Under 300 live same-type reads, only images with utType switched: JPEG (64x85 and 975x1280), copy(colorSpace:) of a JPEG, gain-map JPEG SDR and HDR decodes, and HEIC at 975x1280 (not at 64x85). Masked JPEGs, a 975x1280 crop of a JPEG, PNG/TIFF at 64x85 and all non-ImageIO images did not switch. The regression test now also requires each render to equal the render of an owned canonical-decode bitmap, records the positive control as a warning when the switch is absent, and compares active pixel bytes row by row. New tests cover masked backgrounds, a tagged headroom bitmap, gain-map JPEG and HEIC HDR decodes, and pass-through of non-ImageIO images. Approved goldens unchanged. AC4 re-measured because the JPEG path now adds a coverage draw (debug build, before -> after, same session): corpus 18.0 -> 14.4 ms, 167 -> 182 MB; 12 MP 21.9 -> 33.0 ms, 272 -> 442 MB; 12 MP background plus fallback 24.3 -> 51.5 ms, 291 -> 580 MB.

2026-11-30 lead: AC#3 checked. Moved goldens are the four the owner approved (docc-mask-ground-before/after snapshots and the two DocC PNGs), listed and explained in CHANGELOG; they did not move again in repair round 1 (beb2b54). No FrozenRenderReference golden moved, so no census was needed. Repair round 1 closed the cross-model review findings: only ImageIO-created images (non-nil utType) are copied, content headroom is preserved, and an image whose attached mask the copy would drop is passed through unchanged.

2026-11-30: merged in PR #37 (4dcb731). Owner accepted the 12 MP memory and time cost for now.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
An ImageIO-created caller image (non-nil utType) used as an .original or .blurred background or an .originalImage mask fallback is copied into a bitmap Aski owns before Core Image reads it, keeping layout and content headroom; images whose attached mask the copy would drop, and all non-ImageIO images, pass through unchanged. Four approved mask-ground goldens were re-recorded. Merged in PR #37 (4dcb731). Accepted cost (owner, 2026-11-30, for now): a 12 MP JPEG background costs about 11 ms and 170 MB more at peak on a debug build.
<!-- SECTION:FINAL_SUMMARY:END -->
