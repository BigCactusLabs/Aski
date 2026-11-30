---
title: "ASKI-78 AC#1 - ShapeData drift selection census and per-OS raster cost"
slug: 2026-11-30-aski78-shapedata-drift-census
date: 2026-11-30
status: complete
subsystem: [shape-context, meta]
summary: "Costing readout for ASKI-78 AC#1, pre-registered before any census number was read; no PASS or KILL. Control: committed ShapeData. Treatment: the loaded channels regenerated in memory on macOS 27.2.1 (M5 Max) with the committed BuildStandardVectors recipe. The audit reproduces the ASKI-97 record row for row (9 of 10 sets drift, largest loaded-channel delta 0.00594). Selection-ceiling census, 76 columns, oversample 2, exact lattice, both naturals corpora: on the frozen-reference blocks row R_MAE and R_GMSD are 1.0000 and 0 and 1 of 7752 cells change glyph; standard changes 61 and 98 cells with R_MAE 0.9998 and 0.9994; braille is identical; five sparse sets render all-blank on both sides, so the census cannot see their drift. The note also counts the per-OS raster maintenance cost from the repository."
results: [docs/Research/Results/2026-11-30-aski78-drift-census]
related_specs: [docs/Research/2026-11-24-aski78-rasterizer-options.md, docs/Research/2026-09-04-aski51-core-text-drift-policy.md, docs/Research/2026-09-02-aski-31-lattice-no-harm.md, Tools/BuildStandardVectors/BuildStandardVectors.swift, Tools/AskiToolSupport/FrozenRenderReference.swift]
datasets: [docs/Research/Corpus/nasa-steerable-v1, docs/Research/Corpus/nasa-structure-v1]
runners: [AskiColorLab, BuildStandardVectors]
next_action: "AC#1 costing is recorded. The owner decision of 2026-11-24 stands: pre-register the staged experiment rule and run Stage 0 and Stage 1; regeneration stays blocked."
---

# ASKI-78 AC#1 - ShapeData drift selection census and per-OS raster cost

**Task:** ASKI-78, AC#1 only. **Executed:** 2026-11-30 (UTC). **Base:** `11d3f40c`.
This note is a costing readout. It records no decision and no mechanism; the
[2026-11-24 owner decision](2026-11-24-aski78-rasterizer-options.md#owner-decision-2026-11-24)
stands, and ShapeData regeneration stays blocked. No `.bin` file is written or committed.

Sections 1 to 4 were committed at `a47e5ad` before any census was run. Results follow in section 5.

## 1. Host

| Item | Value |
| --- | --- |
| Hardware | MacBook Pro (Mac17,11), Apple M5 Max, 64 GB |
| macOS | 27.2.1 (26B8132) |
| Xcode | 27.2 (27B52) |
| Swift | Apple Swift 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1), arm64-apple-macosx27.2.0 |

The committed ShapeData predates macOS 27. The ASKI-77 and ASKI-97 audits ran on macOS 27.0
and 27.0.1 on a different host; this is the first audit recorded on macOS 27.2.1.

## 2. Audit reproduction (read before the census)

`just audit-vectors --output-dir <scratch>` (debug build, the documented recipe) at `11d3f40c`
exits 1 with `Vector drift audit: 10 sets; max delta 0.0451757461; sort permutation changed:
yes; trigger: FIRED`. Its outputs are retained as [audit-glyph-drift.csv](Results/2026-11-30-aski78-drift-census/audit-glyph-drift.csv),
`audit-set-summary.csv` and `audit-summary.md` in the same result directory.

Reconciliation with the recorded figures:

- **9 of 10 sets drift.** Braille is byte-identical (256 rows, all zero); the other nine are not.
  This matches ASKI-77 and ASKI-97.
- **Largest loaded-channel delta 0.0059.** Brightness 0.00594294071 (blocks), raw density
  0.0059068203, 60D shape lanes 0.00560100377. This matches the 0.0059 recorded on 2026-11-24.
- **Retired-block maxima.** Orientation histogram 0.0451757461, radial peak 0.0175711215, the
  0.0452 headline.
- **Rows over tolerance.** 91 of 158 non-braille rows exceed 0.001 in a loaded channel, 127 in
  any channel. Eight sets exceed the tolerance on loaded channels; `lines` (largest loaded delta
  0.000408530235) fires only through the retired block. The standard set's sort order changes.
- **Row-for-row identity.** All 414 rows of `glyph-drift.csv` and all 10 rows of
  `set-summary.csv` are string-identical to the ASKI-97 copies in
  [2026-11-05-aski97-render-drift](Results/2026-11-05-aski97-render-drift/) (macOS 27.0.1,
  26A434, Xcode 27.0, recording host). No mismatch was found. Identical unsigned-delta CSVs do
  not prove identical bytes (the 2026-11-24 note gives the reason), so this does not settle Stage 0
  of the staged experiment.

## 3. Pre-registered readout

**Control.** Committed ShapeData, loaded by `StandardCharacterSet` as production loads it.

**Treatment.** The three channels production loads (normalized brightness, raw density and the
60D shape lanes) and the brightness-sorted glyph order, regenerated in memory on this host with
the committed builder recipe in `Tools/BuildStandardVectors/BuildStandardVectors.swift`: system
Courier at 32 pt through `CTFontCreateWithName`, `RasterizedCharacterSet` at 64x64 for the nine
Core Text sets, `BrailleRasterizer` for braille, ascending-brightness sort. The retired v3
structure block is not computed because production reads and discards it. The regenerated set
reaches the census through a lab-only `ASCIICharacterSet` conformer. Nothing else changes: the
same converter settings, corpus pixels, lattice, candidate scoring rasters and oracles are used on
both sides. A unit test checks that the lab regeneration equals the loaded channels decoded from
`BuildStandardVectors.generateSingleCharsetBin` for every set, and a second test checks that the
lab conformer filled from committed bytes reproduces the control picks.

**Fixtures.** The two naturals corpora the frozen-reference census uses
([ASKI-31](2026-09-02-aski-31-lattice-no-harm.md)): `nasa-steerable-v1` and `nasa-structure-v1`,
three images each.

**Instrument.** `aski lab color selection-ceiling`, release build, under the shared gate lock,
`--columns 76 --oversample 2`, exhaustive census (`--stride 1`), all ten built-in sets, once per
corpus per side. The census reads the converter's own sampling geometry, so it measures through the
exact lattice. The frozen-reference row is `blocks`, 76 columns, oversample 2, as in ASKI-31; the
other nine sets are reported per charset.

**Metrics.** Arm `P` (the converter's rendered pick) per-cell means from the CSV. For each corpus and
charset: `R_MAE = treatment / control` and `R_GMSD = treatment / control`, four decimal places,
with RMSE, SSIM and HaarPSI reported alongside. Glyph change: the number and share of cells whose
rendered character differs between the committed and regenerated converters, counted per fixture,
both for the census converter and for the full `FrozenRenderReference` conversion settings
(contrast 0.15, Display P3, `.wide`) with the character set swapped.

**Sanity conditions.** Braille must give `R = 1.0000` and zero changed cells, because its bytes are
identical. Control and treatment must score the same `cells` count per row. A failure of either is
reported as an instrument fault before any ratio is read.

**No promotion rule.** This census does not issue PASS, KILL, HARM or NO HARM. To place the
numbers, the existing frozen-reference no-harm guard is `R_MAE <= 1.0100` on both corpora
(ASKI-30/28 rule, used by ASKI-31), with `(1.0100, 1.0300]` read there as inconclusive and
`R_MAE > 1.0300` as harm, the +3.0% promotion bar mirrored. GMSD is reported and cannot gate
(house-oracle audit). A ratio of exactly `1.0000` is neither better nor worse; a `nan` is never read
as a pass. Those values are context only here.

## 4. Maintenance cost of per-OS rasters

Facts from the repository at `11d3f40c`; the recommendation stays the one in the 2026-11-24 note.

- **Files.** Ten ShapeData v3 files in `Sources/Aski/Resources/ShapeData/`, 119,534 bytes in total;
  braille.bin is 73,759 bytes and the nine Core Text sets are 45,775 bytes. `Package.swift`
  copies the directory into the Aski bundle, so every file ships in every app.
- **What a per-OS or per-host key multiplies.** Full per-key `.bin` sets: nine Core Text files,
  45,775 bytes per key (braille is font-free and byte-identical across the recorded OS pair). In
  the bundle that is shipped weight per key; under `Tools/` or `Tests/` it is repository weight
  only. Per-key digests: ten SHA-256 values per key (or 414 per-glyph values for diagnosis).
  The key has at least two parts: macOS build, and the hashes of the system Courier and the
  Menlo fallback font files. Host chip is added only if same-OS host dependence is shown (Stage 0).
- **Regeneration steps per key.** `just regen-vectors` writes all ten files in place
  (`BuildStandardVectors` with no `--output-dir` for regeneration); a per-key store needs a
  destination per key, which the builder does not have today. Each authorized regeneration also
  needs the AGENTS.md frozen-reference no-harm census, because bytes made on one OS mix the
  intended change with OS drift.
- **Audit steps per key.** `just audit-vectors --output-dir <dir>` compares fresh in-memory bins
  with the single committed set. It records OS, Xcode and Swift provenance but keys nothing on
  them; a per-key audit needs a key lookup and a committed baseline per key.
- **Gates that would need to select a variant.** Production loading
  (`StandardCharacterSet.load`, one bundle resource per set name, `GlyphBank` provenance
  `.committedAsset`); `VectorDriftAuditTests`; `StandardCharacterSetScalarValidationTests` (reads the committed directory); `Scripts/package-cli.sh` (checks each
  `ShapeData/<charset>.bin` is present and non-empty); those of the 4 `.txt` and 88 PNG snapshots under `Tests/AskiTests/__Snapshots__/` that
  convert through a built-in set;
  `FrozenRenderReferenceTests`; and the research replay manifests that pin the ten SHA-256 values
  (for example `Scripts/research/aski89-2026-11-15/common-source-hashes.json` and
  `Scripts/research/aski86-2026-11-13/native-readout.json`).
- **Recurring cost.** One audit run and one baseline commit per new OS build per maintainer host,
  as the 2026-11-24 note states.

## 5. Results

### 5.1 Runs

Instrument commit `74f4b3ba` (the lab option and its tests; the CSV `gitSHA` column), one
release build of `AskiColorLab`, each run under the shared gate lock, serial, with a 4 GB
resident-memory abort that did not fire (peak 0.16 to 0.30 GB). All four runs exited 0.

```bash
AskiColorLab selection-ceiling --charset standard,minimal,blocks,dots,lines,diagonal,cross,diamond,mixed,braille \
  --columns 76 --oversample 2 --corpus <CORPUS> --output control-<c>.csv
AskiColorLab selection-ceiling --charset <same> --columns 76 --oversample 2 --corpus <CORPUS> \
  --shape-data regenerated --output treatment-<c>.csv     # also writes treatment-<c>-paired.csv
```

`<CORPUS>` is `docs/Research/Corpus/nasa-steerable-v1/assets` (`steer`) or
`docs/Research/Corpus/nasa-structure-v1/assets` (`struct`). Artifacts:
[2026-11-30-aski78-drift-census](Results/2026-11-30-aski78-drift-census/). `ratios.csv` is derived from
the four census CSVs (arm `P` rows) and the two paired CSVs.

### 5.2 Sanity conditions

Both held. Braille gives `R = 1.0000` under every oracle on both corpora and zero changed cells
under both recipes. Every control and treatment row scores 7752 cells (three fixtures of 34 x 76).
The seam tests passed before the runs (section 6).

### 5.3 Frozen-reference row

`blocks`, 76 columns, oversample 2, arm `P`:

| corpus | R_MAE | R_GMSD | changed cells, census converter | changed cells, FrozenRenderReference settings |
| --- | ---: | ---: | ---: | ---: |
| nasa-steerable-v1 | 1.0000 (identical means) | 1.0000 (identical means) | 0 of 7752 | 0 of 7752 |
| nasa-structure-v1 | 1.0000 (1.0000295) | 1.0000 (0.9999552) | 1 of 7752 | 1 of 7752 |

Two of the eight blocks glyphs drift in loaded channels: ▒ (U+2592; brightness 0.00594, shape
0.00143) and ▓ (U+2593; brightness 0.00149). Across both corpora the regenerated set changes one
rendered cell of 15,504 on this host, under either recipe. Arm `P` uses two blocks glyphs on
nasa-steerable-v1 and three on nasa-structure-v1. For placement only: both ratios are far inside the
1.0100 no-harm guard.

### 5.4 Per charset, arm `P`

nasa-steerable-v1:

| charset | glyphs | glyphs used (P, control) | blank share (P, control) | MAE control | MAE treatment | R_MAE | R_GMSD | R_RMSE | R_SSIM | R_HaarPSI | changed cells, census | changed cells, frozen reference |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| standard | 95 | 11 | 0.387 | 0.24092 | 0.24087 | 0.9998 | 0.9998 | 0.9998 | 1.0000 | 1.0001 | 61 | 57 |
| minimal | 10 | 1 | 1.000 | 0.24525 | 0.24525 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| blocks | 8 | 2 | 0.000 | 0.56405 | 0.56405 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| dots | 8 | 1 | 1.000 | 0.24525 | 0.24525 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| lines | 12 | 1 | 0.000 | 0.29825 | 0.29825 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| diagonal | 4 | 1 | 1.000 | 0.24525 | 0.24525 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| cross | 5 | 1 | 1.000 | 0.24525 | 0.24525 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| diamond | 4 | 1 | 1.000 | 0.24525 | 0.24525 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| mixed | 12 | 1 | 0.000 | 0.28779 | 0.28779 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| braille | 256 | 12 | 0.362 | 0.24083 | 0.24083 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |

nasa-structure-v1:

| charset | glyphs | glyphs used (P, control) | blank share (P, control) | MAE control | MAE treatment | R_MAE | R_GMSD | R_RMSE | R_SSIM | R_HaarPSI | changed cells, census | changed cells, frozen reference |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| standard | 95 | 15 | 0.233 | 0.25347 | 0.25331 | 0.9994 | 0.9972 | 0.9985 | 0.9991 | 1.0001 | 98 | 110 |
| minimal | 10 | 1 | 1.000 | 0.25010 | 0.25010 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| blocks | 8 | 3 | 0.001 | 0.56149 | 0.56151 | 1.0000 | 1.0000 | 1.0000 | 1.0008 | 0.9999 | 1 | 1 |
| dots | 8 | 1 | 1.000 | 0.25010 | 0.25010 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| lines | 12 | 1 | 0.000 | 0.30285 | 0.30285 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| diagonal | 4 | 1 | 1.000 | 0.25010 | 0.25010 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| cross | 5 | 1 | 1.000 | 0.25010 | 0.25010 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| diamond | 4 | 1 | 1.000 | 0.25010 | 0.25010 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| mixed | 12 | 2 | 0.000 | 0.29288 | 0.29288 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |
| braille | 256 | 17 | 0.060 | 0.25731 | 0.25731 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 1.0000 | 0 | 0 |

Every `R_MAE` lies between 0.9994 and 1.0000; every `R_GMSD` between 0.9972 and 1.0000. Only
`standard` moves at four decimals: 61 and 98 changed cells under the census converter (0.8 and 1.3
percent of cells), 57 and 110 under the FrozenRenderReference settings, with MAE and GMSD both
slightly lower in the treatment. The standard set is also the set whose brightness sort order
changes.

### 5.5 What the census cannot see

Under the census converter five sets render an all-blank grid on both sides (glyphs used 1, blank
share 1.000): `minimal`, `dots`, `diagonal`, `cross` and `diamond`. `lines` and `mixed` use one or
two glyphs. This is the documented log-polar limitation for small sets (a glyph whose ink misses the
bins a cell query reaches never beats a space), not a property of the drift. Their `R = 1.0000` and
zero changed cells therefore say nothing about how their drifted vectors would select where those
glyphs are reachable. The census is sensitive to the drift only through `standard`, `blocks` and
`braille` on these corpora. The FrozenRenderReference-settings paired counts are also zero for
those seven sets.

## 6. Instrument checks

- `RegeneratedShapeDataTests` (Tests/AskiTests/RegeneratedShapeDataTests.swift): the lab character
  lists equal `BuildStandardVectors.allSets`; for all ten sets the lab regeneration's scalars,
  brightness, raw density and 60 shape values equal, bit for bit, the loaded channels decoded from
  `BuildStandardVectors.generateSingleCharsetBin` on this host; the lab conformer filled from
  committed bytes picks the same glyph as `StandardCharacterSet` in every cell of one corpus fixture
  for all ten sets under both recipes; the `--shape-data` default is `committed`.
- Committed ShapeData was not written: the ten SHA-256 values at the end of the run equal those at
  `11d3f40c`.

## 7. Reading

This is a costing input, not a verdict. On this host, with the frozen-reference census rows, the
macOS 27.2.1 drift in the loaded channels changes 0 and 1 of 7752 blocks cells and leaves the
frozen-reference MAE and GMSD equal to four decimals. The selection effect that is visible at all
is in `standard` (about 1 percent of cells, ratios at or below 1.0000), and seven sets cannot show
an effect on these corpora. The census was run on one host; it says nothing about the Stage 0
question of host dependence at a fixed OS build. The owner decision of 2026-11-24 is unchanged:
regeneration stays blocked until the staged experiment selects a mechanism.
