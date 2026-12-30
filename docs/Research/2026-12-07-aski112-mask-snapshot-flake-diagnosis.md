---
title: "ASKI-112 - concurrent translucent glyph drawing explains the MaskSnapshotTests one-pixel flake"
slug: 2026-12-07-aski112-mask-snapshot-flake-diagnosis
date: 2026-12-07
status: complete
subsystem: [meta]
summary: "Diagnosis of the intermittent one-pixel, off-by-one failure of docc-mask-ground-before. Core Graphics corrupts the cell raster when two or more threads draw translucent glyphs or shapes into separate 8-bit contexts at once. A harness reproduced the flake's exact signature (one pixel, one level) and larger corruption: 19.9-21.2% of snapshot renders differed from the serial reference with 8 threads, 0.04% with 2, 11.5% when the other threads drew translucent glyphs and 0% when they drew opaque ones; every serial control and every lock arm was 0. The Core Image stage and the snapshot comparison never differed. Antialiasing off and a 16-bit context did not remove the corruption, unlike the forum report that opened this lead; one process-wide lock around the drawing did, in two measured patch shapes. Product renders made concurrently are affected, not only the test. Fix (lead ruling): one process-wide lock, RasterDrawLock, held per raster loop at every Aski site that draws antialiased or translucent content; on the fixed tree every per-site, mixed-path and snapshot arm is 0 mismatched, and a permanent regression test covers each locked site."
related_specs: [Tests/AskiTests/MaskSnapshotTests.swift, Sources/Aski/Effects/Internal/CellRasterBuilder.swift, Sources/Aski/Renderers/ImageRenderer.swift, Sources/Aski/Effects/ASCIIGrid+Effects.swift, Scripts/research/aski112-2026-12-07/README.md]
next_action: "None for the flake: three consecutive just check runs passed on the integrated batch branch, the test and tool helpers that drew glyphs outside the lock now take it, and blotter cut bl_00a656873d4745d045cc is resolved. ASKI-118 has since removed the remaining limit: an .originalImage mask fallback is copied into memory Aski owns before the lock is taken."
---

# ASKI-112 - concurrent translucent glyph drawing explains the MaskSnapshotTests one-pixel flake

Run on 2026-12-07 at base `5fee570`, on one Apple M5 Max host with macOS 27.2.1 (26B8132)
and Xcode 27.2 (27B52), Apple Swift 6.4.2. The harness, its README and every run's raw output
are in [Scripts/research/aski112-2026-12-07](../../Scripts/research/aski112-2026-12-07/README.md).
The renders ran in a debug test build; the benchmark captures used the release build of
`just bench`.

## Result

The snapshot's cell raster is drawn with Core Text into an 8-bit bitmap context, one glyph at a
time, with a translucent fill colour that changes per cell. When another thread in the same
process draws translucent glyphs or shapes into its own 8-bit context at the same moment, Core
Graphics sometimes writes wrong coverage into one glyph cell. Core Image then blends that raster
over the photo, which shrinks most of the error; when the corrupted glyph is faint, one output
pixel moves by one level, the signature recorded in the gate. The harness reproduced that exact
signature and the larger form of the same defect, and one process-wide lock around the glyph
drawing removed both. The defect is in the product path: any caller that renders on two threads
at once can get wrong pixels.

## The render path (trace)

The test calls `renderSameSourceMask` with `groundColor: nil`
([MaskSnapshotTests.swift:160-204](../../Tests/AskiTests/MaskSnapshotTests.swift)). The
composition's background is `.original`, so `ASCIIGrid.renderImage` takes the effects path
([ASCIIGrid+Effects.swift:25-50](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift)) into
`EffectsRenderEngine.renderASCIIGridSync` (:243-288).

| Step | Where | Drawing |
| --- | --- | --- |
| Cell raster | [CellRasterBuilder.swift:43-101](../../Sources/Aski/Effects/Internal/CellRasterBuilder.swift) | `CGContext` 8 bits per component, RGBA premultiplied last, the grid's colour space, default antialiasing; per cell `setFillColor` with alpha `cell.alpha * cell.coverage` (`.multiplyCoverage`, :73-80), then `CTLineDraw` (:100) |
| Coverage mask | [CoverageImageBuilder.swift:23-102](../../Sources/Aski/Masking/CoverageImageBuilder.swift) | bytes copied into an 8-bit gray context; no drawing |
| Fallback and background | [MaskFallbackImageFactory.swift:27-28](../../Sources/Aski/Masking/MaskFallbackImageFactory.swift), [BackgroundResolver.swift:19-20](../../Sources/Aski/Effects/Internal/BackgroundResolver.swift) | `OwnedBitmapImage.materialize` (ASKI-115) draws the source into an alpha-only context to compare coverage ([OwnedBitmapImage.swift:104-121](../../Sources/Aski/Effects/Internal/OwnedBitmapImage.swift)); an opaque image draw |
| Composite | [ASCIIGrid+Effects.swift:529-600](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift) | Core Image: background, fallback blended by the coverage mask, glyph raster source-over, presence mask |
| Output | [ASCIIGrid+Effects.swift:279-285](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift) | `createCGImage` on the shared `CIContext`, RGBA8, sRGB |
| Comparison | swift-snapshot-testing `NSImage.swift`, `context(for:)` | both images drawn into new 8-bit premultiplied contexts, then `memcmp` |

`MaskSnapshotTests` is `@MainActor` and `.serialized`, so its own tests do not overlap, but
the core phase runs every other suite in parallel. 45 test files call `renderImage` or
`renderCIImage`, and several draw translucent glyphs: masked grids with soft edges or partial
coverage (`ASCIIConverter+MaskTests`, `MaskFallbackCharacterTests`, `AnimationMaskCompositionTests`,
`PropertyBasedTests` and others).

At the failing pixel (197, 141) the serial cell raster holds premultiplied (46, 47, 50, 80): a
partly covered, translucent glyph pixel. The serial render equals the committed golden at
`5fee570`. That golden was re-recorded by ASKI-115 (`f85a7ec`); both recorded gate failures
predate it, and the mechanism below does not involve the decode path ASKI-115 changed.

## Measurements

Every arm compares each render with a serial reference made first in the same process.
"Renders" counts rounds times threads.

| Arm | Threads | Renders | Differ | Notes |
| --- | --- | --- | --- | --- |
| serial (control) | 8, serialized | 8,000 | 0 | run serial-r3 |
| full | 8 | 40,000 | 8,498 (21.2%) | run full-r1 |
| full | 8 | 16,000 | 3,180 (19.9%) | run full-t8-r2; 21 single-pixel differences, 14 of them off by 1 |
| full | 2 | 10,000 | 4 (0.04%) | run full-t2-r2; each 17-64 pixels |
| stress: other threads draw opaque glyphs | 8 | 5,000 + 35,000 | 0 + 0 | run stress-r1 |
| stress-translucent: other threads draw translucent glyphs | 8 | 5,000 + 35,000 | 574 (11.5%) + 5,602 (16.0%) | run stresstr-r2; the snapshot render had 2 single-pixel, off-by-1 differences |
| stages: cell raster alone | 8 | 8,000 | 1,246 (15.6%) | run stages-r1 |
| stages: Core Image graph alone, fixed raster | 8 | 8,000 | 0 | run stages-r1 |
| stages: snapshot comparison redraw alone | 8 | 8,000 | 0 | run stages-r1 |
| replica, 8-bit as production | 8 | 8,000 | 509 (6.4%) | run replica-r1 |
| replica, lock around each `CTLineDraw` | 8 | 8,000 | 0 | run replica-r1 |
| replica, antialiasing off | 8 | 8,000 | 426 (5.3%) | run replica-r1 |
| replica, 16-bit context | 8 | 8,000 | 6,042 (75.5%) | run replica-r1 |
| replica modes, serialized (control) | 8, serialized | 4 x 4,000 | 0 each | run repser-r2 |
| synthetic translucent ellipses and text | 8 | 8,000 | 4,815 (60.2%) | run synthetic-r1 |
| synthetic, lock around each fill | 8 | 8,000 | 0 | run synthetic-r1 |
| synthetic, opaque | 8 | 8,000 | 0 | run synop-r2 |
| full, patch A applied | 8 | 16,000 | 0 | run full-patchA |
| stress-translucent, patch A | 8 | 2,000 + 14,000 | 0 + 0 | run stresstr-patchA |
| full, patch B applied | 8 | 16,000 | 0 | run full-patchB |
| stress-translucent, patch B | 8 | 2,000 + 14,000 | 0 + 0 | run stresstr-patchB |

The replica is a copy of the cell-raster loop; its 8-bit mode is byte-identical to the
production raster in serial. The serial Core Image stage fed the serial raster is
byte-identical to the full serial render.

### Shape of the difference

In the cell raster a difference covers one glyph cell (4.8 x 9.6 pixels at this size): 5-30
pixels with all four channels changed, largest channel deltas up to 206 in the detailed
records. In the final image the same event is usually 10-30 pixels with deltas of 1-25,
because the raster is composited over the photo and the faint glyphs at the mask edge carry
little weight. The size histogram for run full-t8-r2 (3,180 differing renders):

| Pixels | Max 1 | Max 2-3 | Max 4-15 | Max 16-63 | Max >63 |
| --- | --- | --- | --- | --- | --- |
| 1 | 14 | 1 | 3 | 2 | 1 |
| 2-4 | 38 | 27 | 20 | 3 | 4 |
| 5-16 | 54 | 96 | 69 | 74 | 36 |
| 17-64 | 39 | 923 | 804 | 691 | 242 |
| >64 | 0 | 1 | 9 | 22 | 7 |

So the gate's one pixel off by one and the sibling ASKI-117 report of deltas up to 177 are one
effect seen at two points: a corrupted glyph in the raster can differ by more than 100 levels,
and the final composite shows anything from one pixel off by one to a full cell. The flake is
rare in the gate because it needs another suite to be drawing translucent content in the same
microseconds: with 2 threads both drawing the scene the rate was 0.04%, against 20% with 8.

## Hypotheses

- **H1, concurrent Core Graphics drawing: supported, with two corrections to the lead.** Output
  differs only when two or more threads draw at once (all serial controls 0); the difference
  is in the cell raster stage; it needs translucent fills on the other threads (opaque stress 0
  of 35,000, opaque synthetic 0 of 8,000); and one process-wide lock around the drawing removes
  it in the replica, the synthetic pattern and both production patches. The forum report's other
  workarounds did not hold here: antialiasing off still differed in 5.3% of renders, and a
  16-bit context differed in 75.5%. The forum quote came through a page extractor and was not
  checked against the raw page.
- **H2, Core Image nondeterminism: refuted for this signature.** The Core Image graph on the
  shared context, fed a fixed raster on 8 threads, never differed (0 of 8,000), and the full
  render differences start in the raster (15.6% in the raster stage alone).
- **H3, test order or shared state in the test target: not needed and not supported.** The
  harness reproduces the failure in a single suite with no other test running. The test's own
  inputs are deterministic serially (0 of 8,000). Order matters only by deciding which suites
  overlap in time.
- **The snapshot comparison redraw** (a fourth stage checked): 0 of 8,000 under concurrency.

## Product impact

This is more than a test flake. `ASCIIGrid.renderImage` and `renderCIImage` are callable from
any thread, and the async overloads run on the cooperative pool. Two renders in flight at once,
where at least one draws translucent glyphs (masks with soft edges or partial coverage, cells
with alpha below 1, `.multiplyCoverage` with coverage below 1), can return pixels that differ
from a serial render by more than 100 levels inside a glyph cell. Measured: the effects path
(the snapshot scene) and the plain path (`ASCIIGrid.drawCells`, the soft-mask stressor, 16.0%).
Not measured during the diagnosis (see the Fix section for the later measurements) but drawing the same way: the mask-fallback overlay
([ImageRenderer.swift:1103-1158](../../Sources/Aski/Renderers/ImageRenderer.swift), `setAlpha` and
`CTLineDraw`), braille dots ([BrailleRasterizer.swift:81](../../Sources/Aski/CharacterSets/Braille/BrailleRasterizer.swift)),
and the tile fills and strokes with translucent colours
([TileGrid+Rendering.swift:186-200](../../Sources/Aski/Tiles/TileGrid+Rendering.swift),
[TileShading.swift:23-94](../../Sources/Aski/Tiles/TileShading.swift)); the synthetic ellipse
result suggests they are exposed too. A lock inside Aski cannot protect Aski's rasters from
translucent drawing that the host app does on other threads at the same time; that remains
unmeasured.

## Fix options (for the lead's ruling)

Patch cost was measured with one `just bench` capture per variant under the machine lock (no
`NOT QUIET` warning), selection `render-image-gradient-80cols`, `perf-spike-ascii-192x108-no-effects`,
`masked-effects-render-solid-fallback`, `masked-ascii-convert-render-80cols`, and with the
harness `full` arm (8 threads, 8,000 renders, debug build) under the same lock. These are single
captures with 6-253 samples each, not paired comparisons, so differences under about 10% are
within run-to-run noise. Wall clock p50 in milliseconds:

| Workload | Base | Patch A | Patch B |
| --- | --- | --- | --- |
| render-image-gradient-80cols (n=253-258) | 1.668 | 1.686 | 1.639 |
| perf-spike-ascii-192x108-no-effects (n=6) | 15.61 | 16.49 | 15.50 |
| masked-effects-render-solid-fallback (n=8) | 1.591 | 1.827 | 1.615 |
| masked-ascii-convert-render-80cols (n=8) | 2.740 | 3.002 | 2.609 |
| harness, 8 threads, 8,000 renders (s) | 44.6 (1,686 wrong) | 39.3 (0 wrong) | 23.4 (0 wrong) |

1. **Patch B, one process-wide lock held for each whole glyph loop**
   ([CellRasterBuilder.swift:67-103](../../Sources/Aski/Effects/Internal/CellRasterBuilder.swift),
   [ImageRenderer.swift:753-803](../../Sources/Aski/Renderers/ImageRenderer.swift)). Removed every
   difference; no measurable single-thread cost; concurrent throughput rose (23.4 s against
   44.6 s), which suggests Core Graphics already contends internally on this path. Cost: glyph
   drawing for the whole process runs one raster at a time, so a caller rendering many frames in
   parallel gets no parallel speedup in that stage. Goldens do not move (serial output is
   unchanged and still equals the golden).
2. **Patch A, the same lock around each glyph or braille draw** (CellRasterBuilder.swift:90-100,
   ImageRenderer.swift:788-798). Removed every difference; single-thread p50 0-15% slower in this
   capture (lock traffic per cell); throughput 39.3 s. A variant that locks only fills with alpha
   below 1 would follow the opaque result but was not measured.
3. **Either lock extended to the other translucent draw sites** (mask-fallback overlay, braille,
   tile fills and strokes, listed above). Not measured; needed for a complete product fix if the
   ruling covers those paths.
4. **Test-only: isolate the snapshot suites** in their own serial phase of `just check`
   ([justfile](../../justfile) `test-without-video-deadlock`, like the media phase). Removes the
   flake (no overlapping translucent drawers) but leaves the product defect; costs gate time for
   the snapshot suites.
5. **Rejected by measurement:** a 16-bit raster (75.5% differ) and antialiasing off (5.3% differ,
   and it changes every golden). A per-snapshot tolerance does not fit AC#3: the variance is a
   fixable concurrency defect, not inherent backend nondeterminism, and the full defect reaches
   deltas over 100.

## Fix (lead ruling, implemented)

Ruling (lead, 2026-12-07): patch B's shape, one process-wide lock held per raster loop, on
every OS release without an availability gate, shared by every Aski site that draws
antialiased or translucent content with Core Graphics.
[RasterDrawLock](../../Sources/Aski/Renderers/RasterDrawLock.swift) wraps an
`OSAllocatedUnfairLock`; debug builds check that the caller does not already hold it, because
the lock is not recursive. Line numbers below are at the fix commit `7b68a2f`.

| Site | Locked region |
| --- | --- |
| `ASCIIGrid.renderImage(scale:)` | background fill, mask-fallback overlay, glyph and braille loop ([ImageRenderer.swift:264](../../Sources/Aski/Renderers/ImageRenderer.swift)) |
| Exact-width direct arm (also under the supersampled arm) | the same ([ImageRenderer.swift:444](../../Sources/Aski/Renderers/ImageRenderer.swift)) |
| `renderExtendedRangeImage` | background fill and glyph loop ([ImageRenderer.swift:900](../../Sources/Aski/Renderers/ImageRenderer.swift)) |
| Mask-ground branch renderer | both branch contexts' fills, glyph loop and overlay; the coverage images and the Core Image blend run after it ([ImageRenderer.swift:1026](../../Sources/Aski/Renderers/ImageRenderer.swift)) |
| `CellRasterBuilder.makeASCIIRaster` (effects path) | glyph and braille loop ([CellRasterBuilder.swift:70](../../Sources/Aski/Effects/Internal/CellRasterBuilder.swift)) |
| `TileGrid.renderImage` | fills, grout, fallback overlay, tile loop with studs and bevels ([TileGrid+Rendering.swift:114](../../Sources/Aski/Tiles/TileGrid+Rendering.swift)) |
| `TileGrid.renderCellsForRaster` (tile effects raster) | grout and tile loop ([TileGrid+Rendering.swift:339](../../Sources/Aski/Tiles/TileGrid+Rendering.swift)) |
| `CoverageImageBuilder.makeTile` | antialiased gray cell-path fills ([CoverageImageBuilder.swift:166](../../Sources/Aski/Masking/CoverageImageBuilder.swift)) |
| `BrailleRasterizer.rasterize` | dot drawing ([BrailleRasterizer.swift:39](../../Sources/Aski/CharacterSets/Braille/BrailleRasterizer.swift)) |
| `RasterizedCharacterSet` glyph rasteriser | fill and `CTLineDraw` ([RasterizedCharacterSet.swift:109](../../Sources/Aski/CharacterSets/RasterizedCharacterSet.swift)) |

Nesting checked: `drawCells`, `drawMaskFallbackOverlay`, `BrailleRasterizer.draw`, the tile
`drawCells`/`renderCell`/`TileShading` helpers and `drawTileFallbackOverlay` take no lock and
run only inside the regions above; `makeTileRaster` calls `renderCellsForRaster` without
holding the lock; the mask-ground and effects routes return before the plain renderers take
it. The regions contain no `await` (the closure is synchronous) and no Core Image render.

Not locked, with the reason:

- Conversion and encoding image draws:
  [CellSampling.swift:193](../../Sources/Aski/CellSampling.swift),
  [MaskSampler.swift:79](../../Sources/Aski/Masking/MaskSampler.swift),
  [OwnedBitmapImage.swift:120](../../Sources/Aski/Effects/Internal/OwnedBitmapImage.swift) and
  [ASCIIVideoEncoder.swift:193-196](../../Sources/Aski/Video/ASCIIVideoEncoder.swift) draw one
  image (or an opaque fill) per call. Measured unlocked with a translucent source on 8 threads:
  0 / 1,600 each (the encoder as a replica of its private drawing), and 0 / 800 for each of
  them while the other threads drew locked translucent glyphs, which were also 0 / 800. They
  are outside the render path the ruling locks.
- Contexts that draw nothing: the target-width reducer's destination
  ([ImageRenderer.swift:574](../../Sources/Aski/Renderers/ImageRenderer.swift), byte writes),
  `makeASCIIByteImage` ([CoverageImageBuilder.swift:76](../../Sources/Aski/Masking/CoverageImageBuilder.swift),
  byte copy) and the 1x1 fallbacks ([ImageRenderer.swift:1205](../../Sources/Aski/Renderers/ImageRenderer.swift),
  [TileGrid.swift:36](../../Sources/Aski/Tiles/TileGrid.swift),
  [ASCIIGrid+Effects.swift:748](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift)).

### Measurements before and after

A second opt-in harness, [ASKI112SitesTests.swift](../../Scripts/research/aski112-2026-12-07/ASKI112SitesTests.swift),
runs each site on 8 threads at once and byte-compares every output with a serial reference
(debug build). "Before" is the base tree `421ace5` (sites added later were measured on the fixed
tree with the lock body bypassed, marked *); "after" is the fixed tree. Renders mismatched /
renders:

| Site | Before | After |
| --- | --- | --- |
| Plain glyph render, translucent cells | 1,570 / 1,600 | 0 / 1,600 |
| Braille, translucent | 1,580 / 1,600 | 0 / 1,600 |
| Braille, opaque | 0 / 1,600 | 0 / 1,600 |
| Mask-fallback overlay, `.character` | 1,551 / 1,600 | 0 / 1,600 |
| Mask-fallback overlay, `.solid` (alpha 0.7) and `.originalImage` | 0 / 1,600 each | 0 / 1,600 each |
| Exact-width render* | 798 / 800 | 0 / 1,600 |
| Mask-ground branch render* | 780 / 800 | 0 / 1,600 |
| Effects cell raster, translucent* | 777 / 800 | 0 / 1,600 |
| Extended-range render (opaque cells only, as the path requires)* | 0 / 800 | 0 / 1,600 |
| Tile brick render | 315 / 1,600 | 0 / 1,600 |
| Tile pixel-art render | 0 / 1,600 | 0 / 1,600 |
| Tile effects raster | 261 / 1,600 | 0 / 1,600 |
| Tile coverage mask | 620 / 1,600 | 0 / 1,600 |
| `BrailleRasterizer.rasterize`, `RasterizedCharacterSet` | 0 / 1,600 each | 0 / 1,600 each |
| Mixed: tile brick with translucent glyphs | 320 / 800 and 663 / 800 | 0 / 800 and 0 / 800 |
| Mixed: tile pixel-art with translucent glyphs | 0 / 800 and 483 / 800 | 0 / 800 and 0 / 800 |
| Mixed: opaque braille with translucent glyphs | 0 / 800 and 145 / 800 | 0 / 800 and 0 / 800 |

Pixel-art tiles and opaque braille were never corrupted themselves but raised the corruption
of the glyph renders beside them (483 / 800 and 145 / 800, against 28-93 / 800 when the partner
threads drew single images), so they draw inside the lock too. Antialiased edges in an
opaque gray context are affected (tile coverage mask, 39%), while the two glyph-set rasterisers
were not in these runs; they are locked because they draw antialiased content.

The snapshot harness on the fixed tree (`ASKI112ConcurrencyTests`, 8 threads): `full` 0 /
16,000 renders; `stress-translucent` 0 / 1,000 snapshot and 0 / 7,000 translucent renders;
`stress` 0 / 1,000 and 0 / 7,000; `stages` 0 / 1,600 for each of raster, Core Image and
redraw. The serial render still equals the committed golden. Raw output:
[results/](../../Scripts/research/aski112-2026-12-07/results/) (`sites-*.txt`, `fix-*.txt`).

### Regression test

[RasterDrawLockTests](../../Tests/AskiTests/RasterDrawLockTests.swift) runs in the normal gate
(about 0.85 s in a debug build). It renders 11 arms on 8 threads, each byte-compared with a
serial reference made first, every render in an `autoreleasepool`: plain glyphs, braille,
exact-width, mask-fallback overlay, mask ground, effects cell raster, the effects cell raster of
the MaskSnapshotTests scene, tile render, tile raster, tile coverage, and tile with glyphs at
once. Renders per single-site arm are chosen from the unlocked rate so that a missing lock goes
unnoticed with probability (1 - rate)^renders below 1e-6 (the test checks this): for example 0.81^72 = 2.6e-7 for the tile
render, 0.844^88 = 3.3e-7 for the snapshot scene raster, 0.77^56 = 4.5e-7 for tile coverage,
and below 1e-11 for the glyph arms (8 renders at 96-99%). These rates and bounds describe the
suite run alone on 8 workers; when the gate runs suites in parallel, fewer renders overlap and
the bound is weaker. With the lock body bypassed, 20 of 20 runs failed and every arm reported
mismatches in every run (fewest: 3 of 40 tile-coverage renders, 4 of 88 snapshot-scene
renders). Tile coverage was first set at 35% from the per-site harness; those 20 runs pooled
185 / 800 (23%), so the arm now uses 23% and 7 rounds (56 renders). A rerun of the bypass with
56 tile-coverage renders: 20 of 20 runs detected it, 320 / 1,120 renders mismatched (29%),
fewest 8 of 56 in one run. The extended-range path and the two glyph-set
rasterisers showed no unlocked failure, so no test can show their lock missing.

The ASKI-117 probe ([SharedCIContextStressTests](../../Tests/AskiTests/SharedCIContextStressTests.swift))
now runs strict: 0 mismatches in every arm at 200 rounds on 18 workers, debug and release.
Concurrency cost: its `syncPaths` arm rendered 14,400 renders on 18 workers in 66.9 s (debug)
against 800 on one worker in 4.4 s, so glyph rasterisation now runs about one render at a time
across the process. `just bench` was not rerun for this change.

### Drawing the lock cannot cover

Host code that draws translucent text on another thread still corrupts Aski renders: an
unlocked translucent `CTLineDraw` loop running beside locked glyph renders corrupted 15 / 800
of the Aski renders (and 161 / 800 of its own). Unlocked antialiased opaque ellipses and a
gradient-plus-stroke scene did not (0 / 800 each).

Package helpers that draw glyphs, braille or translucent shapes now take the same lock
(review repair, lead ruling): the translucent `CTLineDraw` reference in
[RenderConcurrencyTests](../../Tests/AskiTests/RenderConcurrencyTests.swift), the translucent
soft-mask ellipse in [RasterDrawLockTests](../../Tests/AskiTests/RasterDrawLockTests.swift),
the `BrailleRasterizer.draw` references in
[ImageRendererTests](../../Tests/AskiTests/ImageRendererTests.swift) and
[BrailleRasterizerTests](../../Tests/AskiTests/BrailleRasterizerTests.swift), and the braille and
Core Text drawing in [GlyphCellRaster](../../Tools/AskiToolSupport/GlyphCellRaster.swift), for
which `RasterDrawLock` is `package`. None of these regions calls an Aski function that takes
the lock. Their expected results are unchanged.

Test helpers left unlocked, because their measured analogues did not corrupt Aski renders
(antialiased opaque paths, gradients or strokes, 0 / 800):
  [MaskSnapshotTests.swift:235](../../Tests/AskiTests/MaskSnapshotTests.swift),
  [VideoEarlySelectionIntegrationTests.swift:156](../../Tests/AskiTests/VideoEarlySelectionIntegrationTests.swift),
  [TargetSizePreparationTests.swift:523-541, 594-597, 662](../../Tests/AskiTests/TargetSizePreparationTests.swift),
  [VideoPipelineTests.swift:208](../../Tests/AskiTests/VideoPipelineTests.swift),
  [ImageIODecodeStabilityTests.swift:412](../../Tests/AskiTests/ImageIODecodeStabilityTests.swift).

The other test draws are opaque rect fills or single image draws. The suites were not
restructured.

An `.originalImage` mask-fallback image is drawn inside the locked region, so work that image
defers to draw time (a first decode, a Core Image render, a data-provider callback) runs while
other renders wait, and a callback that renders through Aski is not supported.

## Not done

- One `just check` run on the fixed tree (see the ASKI-112 task notes), not three.
- Older OS releases were not tested, so whether the defect is specific to macOS 26-27 is
  unknown here.
- The benchmark captures are single runs; a decision on patch A versus B on cost grounds would
  need paired captures per the [paired benchmark guide](../agents/paired-benchmarks.md).
