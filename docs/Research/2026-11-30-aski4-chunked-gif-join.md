---
title: "ASKI-4 — chunked in-memory ImageIO GIF destinations joined at byte level"
slug: 2026-11-30-aski4-chunked-gif-join
date: 2026-11-30
status: active
subsystem: [video]
summary: "First arm of the 2026-11-30 ASKI-4 go-ahead. Layout probe recorded; decision rule, K sweep and the substituted RSS instrument pre-registered before any memory or timing capture. Results pending."
next_action: "Run the registered captures and read them out against protocol.json."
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

Pending.
