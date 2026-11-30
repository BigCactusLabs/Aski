---
title: "ASKI-4 — chunked in-memory ImageIO GIF destinations joined at byte level"
slug: 2026-11-30-aski4-chunked-gif-join
date: 2026-11-30
status: complete
subsystem: [animation]
summary: "INCONCLUSIVE under the registered rule. Chunked in-memory ImageIO destinations joined at byte level kept live source bitmaps at K + 1 or fewer at 24, 240 and 1,200 frames and, under a substituted ru_maxrss instrument with a control that grew by 1.23 GB, grew 5.6 to 11.2 MB from 240 to 1,200 frames at K = 4, 8 and 16 (limit 16.8 MB); K = 1 grew 28.8 MB and failed. Byte identity for N <= K, structure and alpha tests pass. The registered colour readout failed on a transparent-background rendered fixture at every memory-passing K, on frames with 1 to 5 opaque pixels. Files were 37 to 530 times larger than the production encoder's on the identical-frame workload. Nothing is promoted."
next_action: "Owner or lead decision: re-register the colour instrument and address file size in a next arm, then confirm memory on the frozen package-benchmark workload before any promotion."
results: [docs/Research/Results/2026-11-30-aski4-chunked-gif-join]
related_specs: [Sources/Aski/Aski.docc/Video.md]
runners: [AskiMotionLab]
---

# ASKI-4 — chunked in-memory ImageIO GIF destinations joined at byte level

ASKI-4 asks for GIF conversion whose peak memory is bounded by a small number of
frames. The 2026-11-13 arm showed that one ImageIO destination keeps every source
bitmap until finalization ([packet](../../Scripts/research/aski4-2026-11-13/README.md)).
This arm encodes every K frames into a separate in-memory ImageIO destination
(`CGImageDestinationCreateWithData`), finalizes and releases it, and streams the
chunk's blocks into one GIF file that Aski writes through a `FileHandle`. It is a
research stage only. The production encoder, `ASCIIGIFEncoder.write`, its public
API and every caller are unchanged; the candidate lives in
[ChunkedGIFWriter.swift](../../Tools/AskiMotionLab/ChunkedGIFWriter.swift).

## 1. Layout probe

[layout-probe.swift](../../Scripts/research/aski4-2026-11-30/layout-probe.swift)
writes GIFs with the same ImageIO calls and properties as the production encoder
(file loop count, per-frame delay, destination count equal to the frame count)
and dumps every block. It covers ten three-frame fixtures (opaque, static, sub-region
change, many colours, alpha stripes, half-transparent rows, a moving opaque island
on a transparent canvas, and opaque/transparent transitions in both directions),
each as one three-frame file and as two chunks (frames 0 and 1, then frame 2),
plus single-frame files at loop counts 0, 1, 2 and 32767. The full dump is
[layout-probe-output.txt](../../Scripts/research/aski4-2026-11-30/layout-probe-output.txt).
Host: macOS 27.2 SDK, Xcode toolchain selected by `xcrun`.

What ImageIO writes on this host:

- The signature is `GIF87a` even though the file carries GIF89a extensions.
- One global colour table for the whole file, sized to the colours used (4, 8 or
  256 entries in the fixtures). No frame has a local colour table. Colour
  resolution follows the table size; the sort flag is 0; background index 0;
  aspect byte 0.
- A `NETSCAPE2.0` application block directly after the global table, with the
  raw iteration count: 0 for infinite, N − 1 for N plays. Loop count 1 omits the
  block. No comment, XMP or other application block appears.
- Every frame has a Graphic Control Extension with the transparency flag set.
  The transparent index is a table entry reserved for it, so it changes with the
  table (5 in a two-frame chunk, 6 in the three-frame file of the same frames).
- Disposal is chosen per file, not per frame. A multi-frame file in which every
  frame is opaque gets disposal 1 on all frames, and frames after the first are
  cropped to the rectangle that changed against the previous frame (a static
  frame becomes a 2 × 2 rectangle). A file in which any frame has a transparent
  pixel gets disposal 2 on all frames, and frames after the first are cropped to
  their non-transparent bounding box. A single-frame file always gets disposal 2.
- The first frame of every file is full canvas, including a frame that is
  transparent except for a small island.
- Delay is stored per frame in the GCE in hundredths of a second.
- The in-memory destination writes the same bytes as the URL destination for every
  fixture (`allInMemoryEqualURL=true`).
- Decoded composed frames of the production encoder match the source alpha
  (thresholded at 128) exactly for every fixture.

What this means for a byte-level join:

- Chunk 1 can be copied verbatim, so a file with N ≤ K frames is the production
  encoder's file byte for byte.
- A later chunk contributes its frames only. A frame that used the chunk's global
  table needs that table as a local table; its GCE and LZW data stay as written,
  and the GCE's transparent index stays valid because it indexes the copied
  table. Delays copy unchanged. Later chunks' NETSCAPE blocks are dropped.
- The first frame of each later chunk is full canvas, so it does not depend on
  earlier content, except through the previous frame's disposal. One case breaks:
  an all-opaque chunk (disposal 1, possibly a cropped last frame) followed by a
  chunk whose first frame has a transparent pixel. The earlier pixels show
  through, where the production encoder (disposal 2 on the whole file) shows
  transparency. Changing only the disposal byte is not enough when the last
  frame is cropped, because disposal 2 clears only that frame's rectangle.
- The writer handles that case by keeping the previous chunk's last image alive
  until the next chunk is encoded. If the previous last frame's disposal is not 2
  and the next chunk's first decoded frame has any alpha below 255, it re-encodes
  that last frame alone (ImageIO writes it full canvas with disposal 2) and writes
  that version. This costs one extra live frame and one extra single-frame encode
  at such a boundary. `opaqueChunkBeforeTransparentFrameIsReencodedWithDisposal2`
  shows that the join without this rule leaks and the join with it matches the
  production encoder's decoded alpha.

The disposal bytes therefore differ from the production encoder's once N > K, but
the decoded composed frames (what AC#2 compares) can match. The probe found no
layout that prevents reproducing current alpha, disposal or delay behaviour, so
the arm proceeded to implementation. These are observations of one macOS host;
iOS is not measured.

## 2. Pre-registration

The frozen rule is [protocol.json](../../Scripts/research/aski4-2026-11-30/protocol.json),
committed before any memory or timing capture. In short:

- K ∈ {1, 4, 8, 16}. Control: the production `ASCIIGIFEncoder().write` over a
  retained array of every rendered frame, which must show growth.
- AC#1, frozen requirement unchanged (no linear accumulation of live original
  bitmaps), on the frozen 2026-11-13 provider fixture at 24, 240 and 1,200 frames.
  Operational form per K: the final `maxLiveCount` at 1,200 frames equals that at
  240 frames and is at most K + 1. The control must keep N providers live.
- AC#4, frozen statistic and limit unchanged: median peak RSS at 1,200 frames
  minus median at 240 frames must not exceed max(16,777,216, 16 × observed
  rendered frame bytes), five AB/BA pairs per K and frame count, one encode per
  process, the frozen 2026-11-13 workload.
- **Substituted instrument.** The frozen rule measured package-benchmark's
  sampled `peakMemoryResident` on a Benchmarks workload. Benchmarks/ is outside
  this run's ownership and `just bench` is not run here. With the lead's approval,
  this run measures `getrusage` `ru_maxrss` (bytes on Darwin, a true process peak)
  at the end of one `aski lab motion gif-chunk-capture` process. Control and
  treatment use the same instrument in the same pairs. If the control does not
  grow under it, the instrument is invalid and the readout is INCONCLUSIVE. The
  readout is a research-stage result under a substituted instrument and does not
  satisfy AC#4 as frozen. A confirmation on the original package-benchmark
  `peakMemoryResident` workload is owed before any promotion.
- AC#2 split: byte identity for N ≤ K; for N > K, equal frame count, loop count,
  canvas, every unclamped delay, the report's sub-floor count and minimum delay,
  and identical decoded alpha for every frame. Colour: per frame, the chunked
  decode's mean absolute 8-bit error against the source must not exceed 1.1 × the
  production encoder's error + 0.5, over pixels opaque in the source and both
  decodes. Basis: per-chunk palettes cannot reproduce the production palette
  exactly; the arm may not quantize more than 10% worse than production, with
  half a code value of slack for near-zero errors.
- Disclosure: the colour rule was written in the test before any colour number
  was read, but its first runs happened before this registration. They failed for
  the transparent-background rendered fixture at K = 4, 8 and 16, where a frame
  has between 0 and about 30 fully opaque pixels. The rule is registered
  unchanged and moved from a gate assertion to an opt-in readout.
- Verdict: PASS-to-next-stage if at least one K passes AC#1, the substituted
  AC#4 check with a growing control, the AC#2 gate tests and every colour row.
  KILL if, with a valid control, the RSS statistic exceeds the limit at every K,
  or AC#1 fails at every K, or the byte-identity or structure tests fail.
  INCONCLUSIVE if the control does not grow, if memory passes but colour fails at
  every memory-passing K, or if invalid captures leave no complete K. Time and
  file size are descriptive. No threshold changes after capture.

## 3. Results

Pre-registration commit 745caa0 at 2026-11-30T05:33:13Z; the release binary was
built after it, and the first capture started at 05:34:05Z. All 120 RSS captures
exited 0, passed their decoded-metadata checks (frame count, loop 0, every delay
0.04 s, 480 × 240 canvas) and were neither retried nor replaced. The observed
rendered frame is 480 × 240 at 1,920 bytes per row, 460,800 bytes, so the limit is
16,777,216 bytes. Raw evidence, the readout and the replay command are in
[the results directory](Results/2026-11-30-aski4-chunked-gif-join/README.md).

### AC#1: live original bitmaps (frozen provider fixture)

Final `maxLiveCount` over each run:

| Mode | 24 frames | 240 frames | 1,200 frames | Rule |
| --- | ---: | ---: | ---: | --- |
| control (production encoder) | 24 | 240 | 1,200 | grows, as required |
| chunked K = 1 | 2 | 2 | 2 | pass |
| chunked K = 4 | 5 | 5 | 5 | pass |
| chunked K = 8 | 9 | 9 | 9 | pass |
| chunked K = 16 | 16 | 17 | 17 | pass |

Immediately before `finish`, every chunked run had one live provider (921,600
bytes, the held last frame); the control had all N (1,105,920,000 bytes at 1,200).
All providers were released after each run. Callbacks cannot see ImageIO's
internal copies; the RSS readout below is the independent check.

### AC#4 under the substituted instrument (ru_maxrss)

Medians of five captures per cell; growth is the median at 1,200 frames minus the
median at 240 frames.

| K | Control growth (bytes) | Chunked 240 | Chunked 1,200 | Chunked growth | Rule |
| ---: | ---: | ---: | ---: | ---: | --- |
| 1 | 1,232,961,536 | 30,064,640 | 58,884,096 | 28,819,456 | fail |
| 4 | 1,233,043,456 | 44,089,344 | 49,692,672 | 5,603,328 | pass |
| 8 | 1,232,977,920 | 47,513,600 | 58,720,256 | 11,206,656 | pass |
| 16 | 1,233,059,840 | 50,495,488 | 59,817,984 | 9,322,496 | pass |

The control grew by about 1.23 GB in every K's pairs (median 1,563.7 to 1,563.8 MB
at 1,200 frames), so the instrument is sensitive. The chunked samples are noisy
relative to the limit: at 1,200 frames the five K = 8 samples span 47.1 to 56.8
MiB and the K = 4 samples 47.3 to 52.6 MiB, so the K = 8 and K = 16 margins
(5.6 and 7.5 MB under the limit) are about one sample spread. Sampled
`phys_footprint` (descriptive) at 1,200 frames had medians of 13.5 to 25.9 MB for
chunked K values against 1,551 MB for the control.

Hypothesis, not tested: K = 1's growth may come from the post-encode verification
reading a 29.6 MB output file, whose mapped pages count as resident, rather than
from the encoder; its sampled `phys_footprint` stayed at 16.0 MB at 1,200 frames.

### AC#2: byte identity, structure, alpha and colour

`AskiChunkedGIFWriterTests` passes: for N ≤ K the joined file equals the production
encoder's file byte for byte (7 fixtures × 4 K × up to 3 frame counts × 3 loop
counts); for N = 2K + 3 the frame count, loop count, canvas, every unclamped delay,
the report's sub-floor count and minimum delay, and every frame's decoded alpha
equal the production encoder's. The failure and cleanup tests pass.

Colour readout against the registered per-frame rule:

| K | Rows | Rows outside tolerance |
| ---: | ---: | ---: |
| 1 | 35 | 0 |
| 4 | 77 | 1 |
| 8 | 133 | 5 |
| 16 | 245 | 6 |

All 12 failing rows are the `renderedClear` fixture (Aski-rendered glyphs on a
transparent background). In each, only 1 to 5 pixels are fully opaque in the
source and both decodes, so one or two pixels decide the frame. The other six
fixtures, including `manyColors` and the opaque rendered fixture, were within
tolerance on every row. [colour-readout.csv](Results/2026-11-30-aski4-chunked-gif-join/colour-readout.csv)
lists every row.

### Time and file size (descriptive)

Medians at 1,200 frames, one encode per process:

| Encoder | Encode wall time (s) | File bytes |
| --- | ---: | ---: |
| control | 2.10 to 2.14 | 55,898 |
| chunked K = 1 | 3.08 | 29,629,233 |
| chunked K = 4 | 2.57 | 7,602,957 |
| chunked K = 8 | 2.43 | 3,931,239 |
| chunked K = 16 | 2.19 | 2,094,228 |

The workload renders the same grid every frame. The production encoder writes
each repeated frame as a 2 × 2 rectangle; the join must start each chunk with a
full-canvas frame and a local colour table, so on this workload its files are 37
(K = 16) to 530 (K = 1) times larger. Animations whose frames change everywhere
would show a smaller ratio; this run did not measure one. No speed claim is made.

## 4. Verdict

**INCONCLUSIVE** under the registered rule. Memory passed at K = 4, 8 and 16 (AC#1
and the substituted AC#4 check with a growing control), and K = 1 failed the RSS
limit. The byte-identity and structure tests passed. But the colour readout failed
at every memory-passing K, so no K passes every registered condition. The colour
failures sit on frames where 1 to 5 pixels carry the statistic; that is a weakness
of the registered colour instrument as much as a finding about the join, and it
was visible before registration (section 2). Resolving it needs a re-registered
colour rule, not a reinterpretation of this one.

This is a research-stage result under a substituted instrument. It does not
satisfy AC#4 as frozen: a confirmation on the original package-benchmark
`peakMemoryResident` workload is owed before any promotion. No acceptance
criterion is checked and nothing is wired into production.

## 5. What a next stage needs

- A colour rule registered before reading, for example pooled over all frames of
  a fixture and including partially transparent source pixels, with a minimum
  sample size. The current per-frame rule cannot judge near-empty frames.
- A file-size answer. One untested hypothesis: encode each chunk with the
  previous chunk's last image as a leading primer frame and drop the primer's
  blocks when joining, so the chunk's first real frame is ImageIO's diff against
  identical content. That would need its own layout probe (palettes differ
  between chunks, so unchanged regions would keep the previous chunk's
  quantization).
- The frozen-instrument confirmation. Proposed (not made) Benchmarks/ change:
  add `gif-render-encode-{control,chunked-k4,chunked-k8,chunked-k16}-{24,240,1200}frames`
  behind `ASKI_GIF_MEMORY_MATRIX=1`, with the 2026-11-13 metrics and
  one-iteration configuration. `AskiBenchmarks` depends only on `Aski`, so the
  writer would first have to move into the library behind
  `@_spi(AskiResearch)`, or the benchmark target would need a dependency on a
  tool target (a `Package.swift` change).
- AC#6: `just check` and `just bench` with unchanged thresholds, after any
  production wiring. Not run here.
- iOS: not measured.
