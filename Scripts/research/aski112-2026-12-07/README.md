# ASKI-112 concurrency harness (2026-12-07)

Research harness for the one-pixel `MaskSnapshotTests.sameSourceCorpusGroundComparison`
flake. It is not part of the gate. The note is
[2026-12-07-aski112-mask-snapshot-flake-diagnosis.md](../../../docs/Research/2026-12-07-aski112-mask-snapshot-flake-diagnosis.md).

[ASKI112ConcurrencyTests.swift](ASKI112ConcurrencyTests.swift) is a Swift Testing suite that
runs only when `ASKI112_ARM` and `ASKI112_OUT` are set. It builds the snapshot's own
inputs (corpus portrait, 60x80 circle mask, 60 columns, Courier Prime 8, `groundColor: nil`),
makes serial references first, then renders on several threads at once with
`DispatchQueue.concurrentPerform` and byte-compares every result with its serial
reference. Each render runs in an `autoreleasepool`; after every round the run aborts above
an 8 GB `phys_footprint`. Rounds are capped at 5000 and threads at 16.

## Run

From the repository root, one run per invocation, then remove the copy:

```bash
cp Scripts/research/aski112-2026-12-07/ASKI112ConcurrencyTests.swift Tests/AskiTests/
xcrun swift build --build-tests
ASKI112_ARM=full ASKI112_ROUNDS=2000 ASKI112_THREADS=8 ASKI112_OUT=/path/to/new/output-dir \
  xcrun swift test --skip-build --filter ASKI112ConcurrencyTests
rm Tests/AskiTests/ASKI112ConcurrencyTests.swift
```

Output: `arm-<arm>.txt` in `ASKI112_OUT` with the serial checks, up to 20 detailed
mismatches per stage, a summary line and a histogram of mismatch sizes (pixels and largest
channel delta). Pixel coordinates use a top-left origin.

| `ASKI112_ARM` | What each thread does per round |
| --- | --- |
| `serial` | the snapshot render (`ASCIIGrid.renderImage` with the test's composition), whole render under one lock (control) |
| `full` | the snapshot render, all threads at once |
| `stress` | thread 0 the snapshot render; the others an opaque plain-path render (32-column gradient, `.system(size: 10)`) |
| `stress-translucent` | thread 0 the snapshot render; the others a plain-path render of a soft-edged masked grid (translucent glyphs, as in `hardMaskVsSoftMask`) |
| `stages` | by round: the production cell raster alone (`CellRasterBuilder.makeASCIIRaster`); the Core Image graph and shared `CIContext` alone, fed a fixed serial raster; the snapshot library's comparison redraw alone |
| `replica` | by round, a copy of the cell-raster drawing loop: 8-bit as production; 8-bit with one process-wide lock around each `CTLineDraw`; 8-bit with antialiasing off; 16-bit context |
| `replica-serial` | the replica modes with each whole render under one lock (control) |
| `synthetic` | by round, the forum-851778 pattern without Aski code: 400 antialiased translucent ellipses and text lines with changing colour and alpha in an 8-bit context; odd rounds hold one lock around each fill |
| `synthetic-opaque` | the synthetic pattern with alpha 1 |

The `full` arm with `ASKI112_ROUNDS=1000` was also run under the machine lock to compare
throughput with the patches below applied.

## Per-site harness (fix phase)

[ASKI112SitesTests.swift](ASKI112SitesTests.swift) runs when `ASKI112_SITES` (a comma-separated
list of site names, or `all`) and `ASKI112_OUT` are set; `ASKI112_ROUNDS`, `ASKI112_THREADS`
and `ASKI112_LABEL` (output file `sites-<label>.txt`) are optional. Each round, every thread
runs the same draw site, or for a `mixed-*` arm even threads run one site and odd threads
another; every output is byte-compared with a serial reference. Sites cover each locked Aski
draw site, the unlocked conversion and encoding image draws, and test-helper drawing patterns.
Copy it into `Tests/AskiTests/` the same way as the suite above. To measure a site without the
lock on the fixed tree, temporarily make `RasterDrawLock.withLock` call `body()` directly,
rebuild, run, and restore the file.

## Patches measured (not committed to production)

- [patch-a-per-draw-lock.diff](patch-a-per-draw-lock.diff): one process-wide `NSLock` around
  each `CTLineDraw` and braille draw in `CellRasterBuilder.makeASCIIRaster` and
  `ASCIIGrid.drawCells`.
- [patch-b-per-raster-lock.diff](patch-b-per-raster-lock.diff): the same lock held for each whole
  glyph loop in those two functions.

Apply one with `git apply`, rebuild, run the arms, then `git checkout --` the two files.

## Results

[results/](results/) holds the `arm-*.txt` output of every run cited in the note, named by run.
The runs `full-r1`, `stages-r1`, `replica-r1`, `synthetic-r1` and `stress-r1` used the first
version of the harness, which had no histogram and no `stress-translucent`, `replica-serial`
or `synthetic-opaque` arms; the other runs used the committed version. `sites-*.txt` are
per-site harness runs (`sites-prefix` on the base tree, `sites-bypass` on the fixed tree with
the lock body bypassed, `sites-fix` and `sites-helpers-fix` on the fixed tree), and `fix-*.txt`
are the snapshot-harness arms on the fixed tree.
