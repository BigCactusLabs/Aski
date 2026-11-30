---
title: "ASKI-78 AC#1 - ShapeData drift selection census and per-OS raster cost"
slug: 2026-11-30-aski78-shapedata-drift-census
date: 2026-11-30
status: active
subsystem: [shape-context, meta]
summary: "Costing readout for ASKI-78 AC#1, pre-registered before any census number was read. Control: committed ShapeData. Treatment: the loaded ShapeData channels regenerated in memory on this host with the committed BuildStandardVectors recipe, nothing else changed. Instrument: the selection-ceiling census on the frozen-reference rows (76 columns, oversample 2, exact lattice) over all ten built-in sets on nasa-steerable-v1 and nasa-structure-v1, MAE and GMSD, plus paired per-cell glyph-change counts. No PASS or KILL; no promotion rule. The audit reproduces the ASKI-97 record exactly on macOS 27.2.1. Results pending."
results: [docs/Research/Results/2026-11-30-aski78-drift-census]
related_specs: [docs/Research/2026-11-24-aski78-rasterizer-options.md, docs/Research/2026-09-04-aski51-core-text-drift-policy.md, docs/Research/2026-09-02-aski-31-lattice-no-harm.md, Tools/BuildStandardVectors/BuildStandardVectors.swift, Tools/AskiToolSupport/FrozenRenderReference.swift]
datasets: [docs/Research/Corpus/nasa-steerable-v1, docs/Research/Corpus/nasa-structure-v1]
runners: [AskiColorLab, BuildStandardVectors]
next_action: "Run the registered control and treatment censuses, commit the CSVs after this readout, and report the ratios and glyph-change counts against the rule in section 3."
---

# ASKI-78 AC#1 - ShapeData drift selection census and per-OS raster cost

**Task:** ASKI-78, AC#1 only. **Executed:** 2026-11-30 (UTC). **Base:** `11d3f40c`.
This note is a costing readout. It records no decision and no mechanism; the
[2026-11-24 owner decision](2026-11-24-aski78-rasterizer-options.md#owner-decision-2026-11-24)
stands, and ShapeData regeneration stays blocked. No `.bin` file is written or committed.

Sections 1 to 4 were committed before any census was run. Results follow in section 5.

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
