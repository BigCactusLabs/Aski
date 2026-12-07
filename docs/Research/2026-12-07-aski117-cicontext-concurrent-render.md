---
title: "ASKI-117 concurrent createCGImage on the shared CIContext"
slug: 2026-12-07-aski117-cicontext-concurrent-render
date: 2026-12-07
status: complete
subsystem: [meta]
summary: "Decision (lead, 2026-12-07): no change to the shared CIContext. No affected OS release (macOS 15.4/15.5, iOS 18.4/18.5) was available: the host runs macOS 27.2.1 and only iOS 27.0 and 27.2 simulator runtimes are installed, so the affected releases are not cleared. On the host, 18 threads calling createCGImage concurrently on EffectsRenderEngine.shared over prebuilt CIImages produced 0 byte mismatches in 18,000 renders in a debug build and 18,000 in a release build, and Thread Sanitizer (1,152 concurrent renders) reported no race; TSan does not instrument Core Image. The same stress found a different defect: concurrent renders whose glyph or mask rasters are drawn by Core Graphics differ from the serial reference (plain glyph renderer, no Core Image: 4,677 of 9,000 debug and 8,193 of 9,000 release renders, largest channel difference 179), while serial controls never differed. That matches Apple forum thread 851778 and belongs to ASKI-112."
related_specs: [Sources/Aski/Effects/Internal/SharedCIContext.swift, Sources/Aski/Effects/ASCIIGrid+Effects.swift, Sources/Aski/Effects/TileGrid+Effects.swift, Sources/Aski/Renderers/ImageRenderer.swift, Sources/Aski/Effects/AskiRenderEngine.swift, Tests/AskiTests/SharedCIContextStressTests.swift]
next_action: "None for ASKI-117. Revisit the decision only if a crash report or a stress run on an affected release (macOS 15.4-15.6, iOS 18.4-18.6) shows a Core Image failure. The Core Graphics concurrent-raster corruption went to ASKI-112, whose RasterDrawLock fix removed the probe's known-issue wrapper; all four arms now pass strict."
---

# ASKI-117: concurrent `createCGImage` on the shared `CIContext`

Apple forum thread [785954](https://developer.apple.com/forums/thread/785954) reports
sporadic `EXC_BAD_ACCESS` crashes in `CIContext` on macOS 15.4/15.5 and iOS 18.4/18.5, and
an Apple DTS reply hedges that serialising calls would likely avoid a "data race within
CI". This note lists where Aski renders through its one shared context, reports a stress
run and a Thread Sanitizer run, and records the decision.

## Decision

**No change** (lead decision, 2026-12-07). Keep the one shared `CIContext` without a lock.
The evidence:

- Apple's [`CIContext` reference](https://developer.apple.com/documentation/coreimage/cicontext)
  says "multiple threads can use the same `CIContext` instance to render `CIImage`
  instances" (checked 2026-12-07; the research leg found the same sentence in 2023 and 2025
  Wayback copies, which were not re-checked). The CIContext.h header in the Xcode 27.2 SDK
  marks the class `NS_SWIFT_SENDABLE`.
- According to the research leg's reading of the forum (the raw pages are behind a bot
  check), the widely reported crash signature in thread 785954 (`hash_table` in
  `libRPAC.dylib`) comes from Xcode's Thread Performance Checker in debug runs: three
  independent forum origins, including DTS reading the attached crash logs. The one
  production report (FB18227187, iOS) has a hedged DTS reading, no named build range and no
  confirmed fix.
- On this host, concurrent `createCGImage` through the shared context produced no byte
  difference, crash or sanitizer report (below).

Limit: the evidence shows nothing about macOS 15.4-15.6 or iOS 18.4-18.6. No affected
release was available (next section), so the host runs are supporting evidence only and
do not clear those releases. Revisit the decision only if a crash report or a stress run
on an affected release shows a Core Image failure; the smallest change for that case is
described at the end of this note.

## Affected releases available

None. The host runs macOS 27.2.1 (26B8132). `xcrun simctl list runtimes` lists iOS 27.0
and two iOS 27.2 runtimes; no iOS 18.4 or 18.5 runtime is installed, and none was
downloaded. This is the recorded statement AC#2 allows.

## Where the shared context is created and used (AC#1)

Line numbers are at `5fee570`.

| Role | Location |
| --- | --- |
| Created (working space extended linear sRGB, `cacheIntermediates: true`) | [SharedCIContext.swift:6-11](../../Sources/Aski/Effects/Internal/SharedCIContext.swift) |
| Held as one process-wide static | `EffectsRenderEngine.shared`, [ASCIIGrid+Effects.swift:179](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift) |
| `createCGImage`, ASCII sync effects tail | [ASCIIGrid+Effects.swift:280](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift) |
| `createCGImage`, ASCII async effects tail | [ASCIIGrid+Effects.swift:331](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift) |
| `createCGImage`, tile sync tail | [TileGrid+Effects.swift:248](../../Sources/Aski/Effects/TileGrid+Effects.swift) |
| `createCGImage`, tile async tail | [TileGrid+Effects.swift:303](../../Sources/Aski/Effects/TileGrid+Effects.swift) |
| `createCGImage`, ASCII plain render with an effective mask ground | [ImageRenderer.swift:1070](../../Sources/Aski/Renderers/ImageRenderer.swift) (`renderImageWithMaskGround`, called from :239 and :407) |
| `clearCaches()` | `AskiRenderEngine.flushCaches`, [AskiRenderEngine.swift:18-20](../../Sources/Aski/Effects/AskiRenderEngine.swift) |

Entry points that reach those calls: the public `ASCIIGrid.renderImage` effects overloads
(sync [ASCIIGrid+Effects.swift:43](../../Sources/Aski/Effects/ASCIIGrid+Effects.swift), async :70),
the `TileGrid.renderImage` effects overloads (sync
[TileGrid+Effects.swift:41](../../Sources/Aski/Effects/TileGrid+Effects.swift), async :66), plain
`TileGrid.renderImage` with a mask ground or a masked mosaic
([TileGrid+Rendering.swift:52 and :65](../../Sources/Aski/Tiles/TileGrid+Rendering.swift)), plain
`ASCIIGrid.renderImage` with an effective mask ground, and `AskiRenderEngine.render`
([AskiRenderEngine.swift:22 and :41](../../Sources/Aski/Effects/AskiRenderEngine.swift)).
The `renderCIImage` overloads return a `CIImage` and render nothing through the context.

Which of them can run concurrently:

- **Library callers.** Every entry point above is nonisolated or on an `AskiRenderEngine`
  actor, and every engine instance uses the same static context. Two engines, an engine
  and a direct `renderImage` call, or one caller on several threads or tasks reach
  `createCGImage` concurrently. Aski's own sources start no concurrent renders: the only
  `concurrentPerform` uses ([GridRowWalk.swift:61](../../Sources/Aski/GridRowWalk.swift),
  [ASCIIConverter+Temporal.swift:165](../../Sources/Aski/Animation/ASCIIConverter+Temporal.swift))
  are in conversion, not rendering, and `Tools/` has no task groups.
- **Video and GIF pipelines.** `convertVideo` renders one frame per pull on the
  `RenderPump` actor ([ASCIIVideoConverter.swift:78, :129, :131](../../Sources/Aski/Video/ASCIIVideoConverter.swift));
  GIF export renders frames in a sequential loop
  ([ASCIIGIFConverter.swift:52, :64, :91](../../Sources/Aski/Video/ASCIIGIFConverter.swift)).
  One conversion is serial; two conversions running at once overlap on the shared context.
- **Tests.** Swift Testing runs suites in parallel in the normal gate, so suites that render
  through the shared context overlap. [AskiRenderEngineTests.swift:207](../../Tests/AskiTests/AskiRenderEngineTests.swift)
  starts eight renders in one task group, and
  [ASCIIGrid+Effects+MaskTests.swift:123, :175](../../Tests/AskiTests/ASCIIGrid+Effects+MaskTests.swift) and
  [ImageIODecodeStabilityTests.swift:260, :291](../../Tests/AskiTests/ImageIODecodeStabilityTests.swift)
  call the shared context directly.

Contexts that are not shared: the video decoder keeps its own lazily created context,
confined to its actor ([ASCIIVideoDecoder.swift:230, :337-339](../../Sources/Aski/Video/ASCIIVideoDecoder.swift));
`aski lab hdr` creates one context per run and uses it serially
([HDRLabCLI.swift:154](../../Tools/AskiHDRLab/HDRLabCLI.swift)); tests otherwise create
their own contexts. No `CIFilter` is held in a static; the static `CIKernel` instances in
[CIKernelLibrary.swift](../../Sources/Aski/Effects/Internal/CIKernelLibrary.swift) are immutable.

## Stress test and sanitizer run (AC#2)

[SharedCIContextStressTests](../../Tests/AskiTests/SharedCIContextStressTests.swift) is opt-in:
it runs only when `ASKI117_STRESS_ROUNDS` is set (1 to 10,000), so the normal gate skips it.
Each arm renders every case once for a serial reference, runs the same rounds on one thread
(serial control), then on 18 threads (`activeProcessorCount`), and compares the raw bytes of
every output with the reference. A crash, a failed render or any byte difference counts.
Each sync iteration runs in an `autoreleasepool`. Arms run one at a time.
Every expectation is strict. Until ASKI-112 landed its fix, the concurrent-phase mismatch
expectation of `syncPaths`, `asyncEngine` and `coreGraphicsOnly` was an intermittent
known issue (`withKnownIssue`); a 16-round run with that wrapper passed with three known
issues recorded and `ciOnly` clean (0 / 576). The ASKI-112 fix (one process-wide lock,
`RasterDrawLock`, around Aski's Core Graphics raster loops) removed the wrapper. The
first results table below was recorded before the fix; the post-fix runs follow it.

| Arm | What runs concurrently | Production call it exercises |
| --- | --- | --- |
| `ciOnly` | `createCGImage` on the shared context over two `CIImage`s built serially (ASCII and tile, with a vignette, film grain and scan lines chain) | The render tails, without any Core Graphics drawing during the concurrent phase |
| `syncPaths` | Full sync renders: ASCII effects, tile effects, ASCII mask ground, tile mosaic mask ground; worker 0 calls `clearCaches()` every 16th round | ASCIIGrid+Effects.swift:280, TileGrid+Effects.swift:248, ImageRenderer.swift:1070 |
| `asyncEngine` | One `AskiRenderEngine` per worker, ASCII and tile with effects; worker 0 calls `flushCaches()` every 16th round | ASCIIGrid+Effects.swift:331, TileGrid+Effects.swift:303 |
| `coreGraphicsOnly` | Plain `ASCIIGrid.renderImage`, which draws through Core Graphics only | None; an attribution control |

Host: Apple M5 Max, 18 cores, 64 GB, macOS 27.2.1 (26B8132), Xcode 27.2 (27B52), Swift
6.4.2. Every run was a `swift test` command-line run, not Xcode, so Xcode's Thread
Performance Checker was not loaded. Tested commit: `faeb915` (the test file on `5fee570`).

| Run | `ciOnly` concurrent | `syncPaths` concurrent | `asyncEngine` concurrent | `coreGraphicsOnly` concurrent |
| --- | --- | --- | --- | --- |
| Debug, 500 rounds | 0 / 18,000 | 3,879 / 36,000 | 793 / 18,000 | 4,677 / 9,000 |
| Release (`-c release -Xswiftc -enable-testing`), 500 rounds | 0 / 18,000 | 25,648 / 36,000 | 7,785 / 18,000 | 8,193 / 9,000 |
| Debug with `--sanitize=thread`, 32 rounds | 0 / 1,152 | 44 / 2,304 | 21 / 1,152 | 32 / 576 |

After the ASKI-112 fix (sources at `7b68a2f`, this probe without the wrapper), same host,
200 rounds, 18 workers, every expectation strict:

| Run | `ciOnly` concurrent | `syncPaths` concurrent | `asyncEngine` concurrent | `coreGraphicsOnly` concurrent |
| --- | --- | --- | --- | --- |
| Debug | 0 / 7,200 | 0 / 14,400 | 0 / 7,200 | 0 / 3,600 |
| Release (`-c release -Xswiftc -enable-testing`) | 0 / 7,200 | 0 / 14,400 | 0 / 7,200 | 0 / 3,600 |

Serial controls were also clean (400, 800, 400 and 200 renders per arm in each build).

Cells are mismatched renders / concurrent renders. Every serial control (1,000, 2,000,
1,000 and 500 renders per arm at 500 rounds) had 0 mismatches, and no run crashed.

- **Which cases differ.** In `syncPaths`, the ASCII effects, ASCII mask-ground and tile
  mosaic mask-ground cases differ; the tile pixel-art effects case had 0 mismatches in every
  run. In `asyncEngine`, only the ASCII case differs. The largest single channel difference
  was 222 (ASCII effects), 204 (mask-ground cases) and 179 (plain glyph renderer).
- **Thread Sanitizer.** The sanitizer build (`--sanitize=thread`, separate scratch path;
  the test binary links `libclang_rt.tsan_osx_dynamic.dylib`) printed no
  `ThreadSanitizer` warning in any arm. TSan instruments Aski's own code and does not
  instrument precompiled frameworks such as Core Image or Core Graphics
  ([Mracek, LLVM Dev Meeting 2017](https://llvm.org/devmtg/2017-10/slides/Mracek-TSan%20APIs%20for%20External%20Libraries.pdf)),
  so its silence clears Aski's code, not the frameworks.

### Reading

- **The shared `CIContext`.** When only `createCGImage` runs concurrently, the output
  stays byte-identical to the serial reference (36,000 renders across the debug and release
  runs, 1,152 under TSan). This host shows no Core Image race.
- **Core Graphics, not Core Image.** The mismatches appear only in cases that draw glyph or
  mask rasters with Core Graphics during the concurrent phase, and they appear at a similar
  or higher rate in `coreGraphicsOnly`, which never touches a `CIContext`. TSan found no
  race in Aski's code on those paths. This matches Apple forum thread
  [851778](https://developer.apple.com/forums/thread/851778) (antialiased translucent drawing
  into separate 8-bit bitmap contexts on several threads corrupts output on 26.x and 27.x);
  that defect is owned by ASKI-112 and was not investigated here. Serialising
  `createCGImage` would not affect it.

## If a later ruling serialises

The smallest change is a lock in `SharedCIContext`
([SharedCIContext.swift](../../Sources/Aski/Effects/Internal/SharedCIContext.swift)): an
`OSAllocatedUnfairLock` and a `createCGImage` wrapper that the five call sites above use
instead of `shared.context.createCGImage`, gated to OS versions below 26 if the ruling is
"affected releases only" (no source names the first or last affected build, so the gate
cannot be narrower). It was not implemented or measured. The benchmark suites in
[AskiBenchmarks](../../Benchmarks/AskiBenchmarks/) render one image at a time, where an
uncontended lock adds a few nanoseconds to a render of milliseconds; the cost would fall on
callers that render concurrently. In the `ciOnly` arm, 18 threads reached 18,000 renders in
2.15 s (release) against 1,000 renders in 0.18 s on one thread, about 1.5 times the
single-thread rate, which is the throughput a lock would give up on this host.
