---
title: "ASKI-107 — fullColor tone and colour baseline"
slug: 2026-11-30-aski107-fullcolor-tone-baseline
date: 2026-11-30
status: complete
subsystem: [color-science]
summary: "Baseline for ASKI-107 AC#1. A default fullColor render at 132 columns and 1760 px keeps 16 to 19 percent of the light of two high-key corpus portraits on #000000 (mean channel error 85 and 109 of 255) and 7 to 12 percent of two low-key images; on #FFFFFF the high-key images reach 149 and 267 percent. The instrument passed all 18 recorded validation rows, including four known-wrong cases. No approach is judged."
next_action: "Owner decision on ASKI-107 AC#2 (approach); this instrument is the measurement for it."
results: [docs/Research/Results/2026-11-30-aski107-fullcolor-baseline]
related_specs: [Sources/Aski/Aski.docc/Rendering.md]
runners: [AskiColorLab]
---

# ASKI-107 — fullColor tone and colour baseline

This note records the protocol for ASKI-107 acceptance criterion 1: a
reproducible measurement of how well a default `--palette fullColor` render
keeps the source's tone and colour, with baseline numbers for the current code.
It does not choose a remedy; that is acceptance criterion 2 and belongs to the
owner. No production code, default or golden changes.

## Command

```bash
xcrun swift run -c release aski lab color fullcolor-baseline --output-dir <new-dir>
```

`--corpus-root` defaults to `docs/Research/Corpus`. The command writes
`selection.csv`, `validation.csv`, `summary.csv` and `run.json`, plus per-cell
CSVs in `cells/`, the measured PNGs in `renders/` and the validation renders
in `validation/`. It exits non-zero, before any corpus image is rendered, if a
validation case fails. Only the four summary files are committed.

## Image selection rule

1. Pool: every `.jpg`, `.jpeg` or `.png` under `docs/Research/Corpus/<corpus>/assets/`,
   in sorted path order.
2. Exclusions, in order: a file whose SHA-256 repeats an earlier file's;
   a file whose decoded colour model is not RGB (colour error is degenerate on
   a grey source); a file whose `assets.csv` stratum is `line-art` (the task
   concerns photographs). Each exclusion and its reason is listed in
   `selection.csv`.
3. Statistic: mean linear-light Rec. 709 luminance of the full-resolution
   decoded image (no EXIF rotation; an image with an orientation other than 1
   is refused).
4. Picks: the two highest-ranked images are `high-key` and the two lowest are
   `low-key`. Ties break by path.

## Render settings

All renders go through the shipped `aski render` argument path
(`RenderArguments.parse(...).execute()`, run in process), and the instrument
reads the PNG and text back from disk.

| Setting | Value |
| --- | --- |
| Columns | 132 |
| Width | `--width 1760` (exact-width renderer) |
| Palette | `fullColor` |
| Grounds | `#000000` and, as the light ground case, `#FFFFFF` |
| Charset, matcher, coverage | defaults: `standard`, `logPolar`, 0 |
| Font | default `.system(size: 10)` |
| Aspect | default `preserveAspect` true |
| Mask | the same image rendered `--palette monochrome --background #000000` |

The mask's text must equal the fullColor render's text for each ground, or
the run stops. The grid's rows and columns must also match the converter's
`samplingGeometry` for the same thumbnail.

## Composition policy measured

The measurement is under the default composition, read from the code at base
`11d3f401c7cb97c8c45f29a140e92b733d90bcf0`:

- `ASCIIConverter.init` defaults `composition` to `.encodedDisplay8Bit`
  (`Sources/Aski/ASCIIConverter.swift:68`); `ToolImageConversion` builds the
  converter without overriding it (`Tools/AskiToolSupport/ToolImageConversion.swift:21-25`).
  The command asserts `converter.composition == .encodedDisplay8Bit` and stops
  otherwise.
- `encodedDisplay8Bit` composites in the target gamut's encoded 8-bit space
  (`Sources/Aski/ColorPipelinePolicies.swift:155-157`).
- `aski render --width` calls `renderImage(font:backgroundColor:targetPixelWidth:preserveSourceAspect:)`
  (`Tools/AskiToolSupport/AskiDemoCommand.swift:139-143`, `preserveAspect`
  default at line 82), which supersamples by 4 (`Sources/Aski/Renderers/ImageRenderer.swift:315-327`).
- Each glyph is drawn in the cell's display colour in the encoded sRGB context
  (`ImageRenderer.swift:459-466`) at alpha clamped to 0...1 (`ImageRenderer.swift:772`).
  Glyph antialiasing over the ground is therefore mixed in encoded sRGB at the
  4x scale.
- Each 4x4 block is then reduced in linear light: un-premultiplied, decoded,
  re-premultiplied, averaged and re-encoded (`ImageRenderer.swift:532-548`,
  `sourceIsLinear` false).
- Cell geometry: advance `0.6 x pointSize`, height `advance x 2.2` under
  preserved aspect (`ImageRenderer.swift:671-681`, `ASCIITileShape.wide` at
  `Sources/Aski/ASCIITileShape.swift:20`). At 1760 px and 132 columns a cell is
  13.333 x 29.333 px. Rows are drawn from the bottom of the image, so the
  sub-pixel slack of the rounded-up height sits above row 0.

## Cell grids

- Render lattice: cell width `W / columns`, cell height `cell width x 2.2`,
  anchored at the bottom edge. The instrument refuses an image whose height is
  not within one pixel above `rows x cell height`.
- Source lattice: the full-resolution source split into equal rows x columns
  rectangles. `samplingGeometry` covers the whole source with the same grid.
- Cell averages are exact area means in linear light, with fractional weights
  for pixels cut by a cell edge. Glyph and ground pixels are assigned to cells by
  pixel centre.

## Metrics

All quantities come from the rendered PNG, decoded to linear sRGB, against the
source.

| Metric | Definition |
| --- | --- |
| Light kept | sum over cells of rendered cell luminance / sum of source cell luminance (Rec. 709, linear) |
| Channel error | mean over cells and channels of \|encode(rendered) - encode(source)\| x 255 |
| OKLab ΔE | Euclidean OKLab distance between rendered and source cell averages; mean and p95 (linear-interpolated percentile) |
| Coverage k | luminance of the mask cell's linear mean: the share of the cell a white glyph lights |
| Glyph-ground ΔL | \|L_OK(glyph) - L_OK(ground)\|, where glyph is the mean rendered colour of pixels whose mask value encodes above 0.5 and ground the mean of pixels whose mask encodes below 0.1. Pixels between are not used. Only cells with both kinds are counted. |
| WCAG ratio | (Y_max + 0.05) / (Y_min + 0.05) of the same glyph and ground colours |

The contrast distribution is reported as mean, p05 and median ΔL, p05 and
median WCAG ratio, and the share below ΔL 0.10 and below WCAG 1.5. These cut
points come from the research report that proposed this measurement; they are
descriptive and are not a verdict.

Every metric is reported for all cells and split by:

- source band: sRGB-encoded source cell luminance on 0...255, `<30`,
  `30...220`, `>220`;
- coverage band: `k < 0.02`, `0.02...0.10`, `0.10...0.20`, `0.20...0.30`, `>= 0.30`.

`blank_cell_ink` on the `all` row is the mean coverage of space cells, a
per-image registration check.

## Instrument validation

Each case and threshold is fixed here; `validation.csv` records observed values.

| Case | Expected |
| --- | --- |
| Synthetic two-colour cells (4 x 3 grid, glyph blocks of known area, integer pitch) | cell means within 1e-6 of the closed form; coverage within 1e-9; glyph-ground ΔL within 1e-6; light kept within 1e-6 |
| Known wrong: the same render darkened to 0.5x linear | light kept ratio 0.5 within 1e-6, and channel error rises |
| Known wrong: grid with one row fewer than the lattice | refused |
| Known wrong: render height two pixels over the height rule | refused |
| Real render: solid white source, fullColor on black vs monochrome mask | pixel-identical; light kept equals mean coverage within 1e-9; mean coverage above 0.05 |
| Real render: solid white source on `#FFFFFF` | light kept 1 within 0.01; channel error at most 1; ΔE at most 0.005 |
| Real render: vertical stripes, four cells black and four white | at least 50 space cells; space-cell coverage at most 0.01; glyph-cell coverage at least 0.05 |
| Known wrong: the stripes lattice shifted half a cell sideways | space-cell coverage above 0.01 (flagged) |

## Comparability with the task's figures

The task reports 17 and 13 percent light kept and mean channel errors of 75 and
52 for two photographs that are not in the committed corpus. The command uses
the same render invocation and the same kind of measurement (linear-light cell
averages of the PNG against the source on the same grid), so its numbers are
the same quantities. They are not the same images, so the values are not
expected to match, and no claim about those two photographs follows from them.
The task's light-ground figures (256 and 577 percent) used a light ground whose
value it does not state; this protocol uses `#FFFFFF`.

## Order of work

The instrument was debugged on an uncommitted tree before this note was
committed. The first development run failed validation and stopped before any
corpus image was rendered: a cell-resolution checkerboard produced no space
cells, and the synthetic contrast case counted cells fully covered by glyph.
The checkerboard was replaced by the stripes case and full cells were excluded
from the contrast check. A second development run passed validation and printed
per-image headline numbers. After that, only unit-test tolerances changed; no
metric, band, threshold or selection rule changed. The recorded capture runs
on the committed instrument.

## Results

Captured at `b0e4ab57d24b713649bab017c6ea8ab8f10b3e28` (the commit that added
this protocol and the instrument, clean tree) on one Apple M5 Max, macOS 27.2.1,
Xcode 27.2, Swift 6.4.2. Files, hashes and provenance are in the
[results directory](Results/2026-11-30-aski107-fullcolor-baseline/README.md).
All 18 validation rows passed. A second run of the same binary on the
development tree gave byte-identical `selection.csv` and `validation.csv`, and
a `summary.csv` identical except for the git SHA column.

Selection: 24 eligible images of 39 files (2 repeated bytes, 9 single-channel,
4 line-art). High-key: `james-lovell-portrait` (mean linear luminance 0.633)
and `mark-lee-portrait` (0.343). Low-key: `multicolor-aurora` (0.0082) and
`earthrise-artemis` (0.0058).

All cells:

| Image | Ground | Light kept | Channel error (0-255) | Mean ΔE | p95 ΔE | Mean k | Median ΔL | p05 ΔL | Median WCAG | Share WCAG < 1.5 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| james-lovell-portrait | #000000 | 18.7% | 109.0 | 0.362 | 0.413 | 0.172 | 0.791 | 0.394 | 12.19 | 0.011 |
| james-lovell-portrait | #FFFFFF | 148.7% | 49.1 | 0.156 | 0.495 | 0.172 | 0.069 | 0.011 | 1.22 | 0.650 |
| mark-lee-portrait | #000000 | 16.4% | 85.2 | 0.305 | 0.381 | 0.137 | 0.625 | 0.261 | 6.66 | 0.073 |
| mark-lee-portrait | #FFFFFF | 266.5% | 101.1 | 0.331 | 0.825 | 0.137 | 0.195 | 0.084 | 1.83 | 0.219 |
| multicolor-aurora | #000000 | 6.9% | 14.6 | 0.144 | 0.189 | 0.017 | 0.226 | 0.179 | 1.25 | 0.828 |
| multicolor-aurora | #FFFFFF | 12020% | 236.6 | 0.825 | 0.903 | 0.017 | 0.431 | 0.275 | 4.50 | 0.000 |
| earthrise-artemis | #000000 | 12.4% | 5.2 | 0.104 | 0.125 | 0.003 | 0.455 | 0.207 | 3.11 | 0.189 |
| earthrise-artemis | #FFFFFF | 17221% | 248.6 | 0.890 | 0.924 | 0.003 | 0.273 | 0.110 | 2.42 | 0.098 |

Contrast columns count only cells with both glyph and ground pixels (10,273,
9,244, 1,351 and 254 cells respectively). Light kept is a ratio of sums, so on
the two low-key images, whose mean source luminance is below 0.01, a white
ground gives ratios in the hundreds.

Band facts read from `summary.csv`:

- No cell in any image reaches mean coverage 0.20 with the standard charset;
  the `k_0.20_0.30` and `k_ge0.30` bands are empty everywhere.
- On #000000, light kept in the `k_0.10_0.20` band is 0.157 to 0.187 for the
  three images that have such cells, against a band mean coverage of 0.142 to 0.176.
- On #000000, source cells brighter than 220 of 255 keep 0.192 to 0.196 of
  their light, with a mean channel error of 119 to 125.
- On #FFFFFF, the same bright source cells keep 1.11 to 1.24 of their light
  with a channel error of 12 to 23, and every one of their cells has glyph-ground
  ΔL below 0.10 and WCAG below 1.5.
- On #000000, source cells darker than 30 of 255 have a median WCAG ratio of
  1.15 to 1.21 where they have glyph pixels.

Against the task's figures: the high-key portraits on #000000 (16.4 and 18.7
percent, errors 85 and 109) are the same quantities as the task's 17 and 13
percent with errors 75 and 52, on different photographs. This run neither
confirms nor contradicts those two values.

No file under `Sources/Aski` changed and no golden moved except the
command-surface golden, re-recorded for the new subcommand. The generated
research index was not regenerated in this change.
