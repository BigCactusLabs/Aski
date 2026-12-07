---
title: "ASKI-107 — per-cell fullColor fit verdict: FAIL"
slug: 2026-12-07-aski107-fullcolor-fit-verdict
date: 2026-12-07
status: complete
subsystem: [color-science]
summary: "FAIL under the frozen rule; the owner ruled that the arm lands as research-only code. The per-cell fit keeps 99.8 to 102.4 percent of the light on three of the four decisive images, with mean channel error 0.48 to 1.93 of 255 and OKLab dE well inside the gates, and holds the contrast floor and renderer fidelity everywhere. It fails james-lovell-portrait: light kept 0.924, channel error 6.89, mean dE 0.0212, p95 0.0628, because 52 percent of its cells are near-white and the floor (glyph at least 0.10 OKLab L above ground) forces the ground below the cell mean (47 percent of cells drift). Nothing retuned. The fit is @_spi(AskiResearch) CellColorFit, reached from the CLI only by aski lab color fullcolor-baseline --cell-color-fit; a rerun after the demotion reproduced every CSV row and render PNG."
next_action: "AC#3 stays open. Promotion needs a newly registered rule and a new decisive run; the trade between tone and glyph legibility seen in the comparison images is one input to that rule. Until then the fit stays research SPI and lab-only."
results: [docs/Research/Results/2026-12-07-aski107-fullcolor-fit]
related_specs: [docs/Research/2026-12-07-aski107-fullcolor-fit-rule.md, docs/Research/2026-11-30-aski107-fullcolor-tone-baseline.md, Sources/Aski/Aski.docc/Rendering.md]
runners: [AskiColorLab]
---

# ASKI-107 — per-cell fullColor fit verdict

Rule: [pre-registered verdict rule](2026-12-07-aski107-fullcolor-fit-rule.md), committed at
`e5bfb49` before any fit output on the decisive images existed. Implementation: `5390f1b`.
Results: [2026-12-07-aski107-fullcolor-fit](Results/2026-12-07-aski107-fullcolor-fit/).

## Run

One capture, `xcrun swift run -c release aski lab color fullcolor-baseline --cell-color-fit`,
at `e5bfb49` on a clean tree; Apple M5 Max, macOS 27.2.1 (26B8132), Xcode 27.2, Swift
6.4.2. Exit 0. **Every render ran serially**, one at a time on one thread, including the
validation and renderer-fidelity renders (the instrument has no concurrent path;
concurrent `renderImage` calls are under investigation as ASKI-112).

Validity: all 23 validation rows pass (the 18 baseline rows and the 5 fit rows, including
both known-wrong cases). The control's `#000000` summary rows equal the
[2026-11-30 baseline](Results/2026-11-30-aski107-fullcolor-baseline/summary.csv) row for
row, SHA column excluded (36 of 36). The SPI grid's render equals the `aski render` PNG on
every image. The run is valid, so the rule gives PASS or FAIL, not INCONCLUSIVE.

## Gated results (per-cell mode)

| Image | Role | Light kept (control → fit) | Channel error /255 | ΔE mean | ΔE p95 | Floor violations | Fidelity violations | Pass |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| earthrise-artemis | low-key | 0.124 → 1.009 | 0.73 | 0.0071 | 0.0131 | 0 / 247 | 0 / 3,338,368 | yes |
| james-lovell-portrait | high-key | 0.187 → **0.924** | **6.89** | **0.0212** | **0.0628** | 0 / 10,265 | 0 / 2,893,440 | **no** |
| mark-lee-portrait | high-key | 0.164 → 0.998 | 1.93 | 0.0070 | 0.0276 | 0 / 9,174 | 0 / 2,744,192 | yes |
| multicolor-aurora | low-key | 0.069 → 1.024 | 0.48 | 0.0030 | 0.0067 | 0 / 1,339 | 0 / 1,447,424 | yes |

Gates: light kept 0.97–1.03, channel error ≤ 4, ΔE mean ≤ 0.02, p95 ≤ 0.05, zero floor and
fidelity violations. Floor counts are non-blank cells checked; fidelity counts are pixels
checked. james-lovell-portrait fails four of the six gates, so the verdict is **FAIL**.

## Why james-lovell-portrait fails

Per source-brightness band (from `summary.csv`, per-cell mode):

| Band | Cells | Light kept | Channel error /255 |
| --- | --- | --- | --- |
| dark (< 30) | 41 | 1.098 | 2.75 |
| mid (30–220) | 4,920 | 1.000 | 1.94 |
| light (> 220) | 5,335 | 0.894 | 11.48 |

The mid band is exact. The loss is in the light band, 52 percent of the image (sky and
suit). In a near-white cell the glyph cannot go above white, so the floor's 0.10 OKLab L
gap is made by darkening the ground, and the mean falls. Solver outcomes over the image:
12.4 percent exact, 40.3 percent floor-binding (floor met with the mean kept), 47.1 percent
drifted, 0.3 percent blank. mark-lee-portrait, the other high-key image, has only 316
light-band cells; it drifts in 1.0 percent of cells and passes. This is the settled AC#2
rule (the floor wins over the mean) costing what it costs on a bright image, not a solver
or renderer fault: the floor and fidelity gates show the grid and render do what the
solver specified.

## Reported, not gated

| Image | Exact | Floor-binding | Drifted | Blank | Pixel ΔL median | Pixel ΔL < 0.10 |
| --- | --- | --- | --- | --- | --- | --- |
| earthrise-artemis | 0.007 | 0.014 | 0.000 | 0.979 | 0.082 | 0.709 |
| james-lovell-portrait | 0.124 | 0.403 | 0.471 | 0.003 | 0.078 | 0.901 |
| mark-lee-portrait | 0.139 | 0.790 | 0.010 | 0.061 | 0.078 | 0.874 |
| multicolor-aurora | 0.067 | 0.193 | 0.000 | 0.740 | 0.086 | 0.791 |

Pixel-measured ΔL sits at 0.078–0.086 although no stored pair is below 0.10. That matches
the synthetic dilution evidence in the rule note (pixel ΔL 0.076–0.082 for pairs stored
exactly at the floor at this cell size): antialiased edges counted as glyph pixels pull
the measured glyph colour toward the ground.

Flat-ground mode on `#000000` (ground pinned):

| Image | Light kept | Channel error /255 | ΔE mean | Drifted | Floor unmet |
| --- | --- | --- | --- | --- | --- |
| earthrise-artemis | 0.374 | 4.34 | 0.101 | 0.013 | 0 |
| james-lovell-portrait | 0.267 | 86.64 | 0.281 | 0.978 | 0 |
| mark-lee-portrait | 0.376 | 50.67 | 0.176 | 0.847 | 0 |
| multicolor-aurora | 0.731 | 7.02 | 0.104 | 0.051 | 0 |

With a black ground a cell can hold at most its glyph's coverage of white, so flat mode
roughly doubles the default's light on the high-key images and stays far from the mean.

## Appearance

Comparison images (default left, fit right, half size):
[high-key](Results/2026-12-07-aski107-fullcolor-fit/comparison-high-key-james-lovell-portrait-default-vs-fit.png),
[low-key](Results/2026-12-07-aski107-fullcolor-fit/comparison-low-key-earthrise-artemis-default-vs-fit.png).
The fit restores the photograph's tone and colour; the portrait is recognisable where the
default is a dark texture. At 13 px cells the glyphs sit 0.10 L above their grounds, so the
render reads first as a mosaic of cell-sized colour blocks and second as characters; on
the dark Earthrise image the near-black cells get faint dark-grey grounds. That trade
between tone and glyph legibility is not measured by any gate here.

## Verdict

**FAIL** (rule section 5): one of four images fails the light, channel-error and ΔE gates.
Nothing was retuned. AC#3 stays open.

## Owner ruling (2026-12-07)

The FAIL stands; nothing is re-registered or retuned. The arm lands as research-only code
and is neither promoted nor removed:

- `CellColorFit`, `ASCIIConverter.cellColorFit` and `ASCIIGrid.cellGrounds` are
  `@_spi(AskiResearch)`, with `CellColorFitOutcome` and `convertReportingCellColorFit`.
  The grounds live in one table on the grid, set through an SPI initializer, so
  `ASCIICell` is unchanged from before ASKI-107 (48-byte stride). The ordinary public
  API is the same as before the arm.
- `aski render --cell-color-fit`, which this note's measurement used at `e5bfb49`, is
  removed. The CLI reaches the fit only through
  `aski lab color fullcolor-baseline --cell-color-fit`.
- The renderers still draw grounds when a grid carries them; default output is unchanged.
- Promotion needs a newly registered rule and a new decisive run. The trade between tone
  and glyph legibility described under Appearance is one input to that rule.

## Reproduction after the demotion

With the render flag gone, the lab renders the fit through the research SPI with the
settings `aski render` uses (`DemoImageIO.encodePNG` for the PNG). The control and mask
renders still go through `aski render`. The check that the SPI path reproduces
`aski render` now compares the SPI path without a fit against the `aski render` control
PNG, per image and on the synthetic ramp (validation row `spi-path-reproduces-cli`,
replacing `fit-spi-reproduces-cli`).

The decisive command was rerun once, serially, at `d6a53d0` (clean tree, same machine).
Exit 0; 23 of 23 validation rows pass; verdict FAIL. `summary.csv` and `gates.csv` equal
the committed files row for row apart from the revision column, `selection.csv` is
byte-identical, and all 20 render PNG SHA-256 values equal those in the committed
`run.json`. The committed results are from the `e5bfb49` capture and were not replaced.
