---
title: "ASKI-107 — fullColor tone and colour baseline"
slug: 2026-11-30-aski107-fullcolor-tone-baseline
date: 2026-11-30
status: active
subsystem: [color-science]
summary: "Protocol and instrument for ASKI-107 AC#1: how much of the source's light, colour and glyph-ground contrast a default fullColor render keeps, measured from the PNG against the source on the same cell grid, on two high-key and two low-key corpus images over black and white grounds. Baseline only; no approach is judged."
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

To be filled from the capture on the committed instrument.
