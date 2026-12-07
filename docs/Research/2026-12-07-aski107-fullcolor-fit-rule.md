---
title: "Pre-registered verdict rule — ASKI-107 per-cell fullColor fit, frozen before the decisive run"
slug: 2026-12-07-aski107-fullcolor-fit-rule
date: 2026-12-07
status: active
subsystem: [color-science]
summary: "Frozen rule for ASKI-107 AC#3. The opt-in per-cell two-colour fit (aski render --cell-color-fit per-cell) is measured on the baseline note's four corpus images at 132 columns and 1760 px, encodedDisplay8Bit, with the baseline instrument. PASS needs, on every image, light kept within 0.97 to 1.03, mean channel error at most 4/255, mean OKLab dE at most 0.02 and p95 at most 0.05, no non-blank cell whose stored glyph/ground pair is under OKLab dL 0.10 (tolerance 1e-6), and no renderer-fidelity violation (one 8-bit level). Flat-ground mode, outcome shares and pixel-measured dL are reported, not gated. Written and committed before any fit output on the decisive images was produced or read."
related_specs: [docs/Research/2026-11-30-aski107-fullcolor-tone-baseline.md, Sources/Aski/Aski.docc/Rendering.md]
runners: [AskiColorLab]
next_action: "Run aski lab color fullcolor-baseline --cell-color-fit once at the committed instrument, apply section 5 mechanically to gates.csv and verdict.txt, and record the outcome in the verdict note. Do not edit any threshold here after the first decisive number is read; append-only addenda are allowed."
---

# ASKI-107 — pre-registered verdict rule for the per-cell fullColor fit

Parent: [fullColor tone and colour baseline](2026-11-30-aski107-fullcolor-tone-baseline.md)
(AC#1). The approach (AC#2) was settled by the owner: one solver, and the contrast floor
wins over the cell mean. This note fixes how AC#3 is judged. It was committed before the
fit had been run on any decisive image; development used unit tests and synthetic
fixtures only (flat fields, ramps, two-tone and uniform glyph grids).

## 1. What is measured

The fit is `ASCIIConverter.cellColorFit` (`CellColorFit`), reached from the CLI as
`aski render --cell-color-fit per-cell`. Per cell, in linear light in the grid's gamut,
with `k` the picked glyph's rendered coverage and `m` the cell's colour:

- the source structure under the glyph gives `d = Cov(alpha, source) / Var(alpha)` per
  channel (zero when the glyph's alpha does not vary over the cell's sampling pixels);
- `F = m + (1 - k) d` and `B = m - k d`, so `k F + (1 - k) B = m`; both are clipped to the
  gamut along the line that keeps `m`;
- if `L(F) - L(B) < 0.10` (OKLab), `F` and `B` are moved apart along that line until the
  floor holds; where no in-gamut pair on the line reaches it, the floor wins and the mean
  moves (`F` brightened, then `B` darkened);
- under `encodedDisplay8Bit` the effective coverage per channel is corrected for the
  encoded-space mixing of antialiased pixels, using the glyph's alpha histogram.

The flat-ground mode is the same solver with `B` pinned to the background.

## 2. Decisive configuration

- Images: the baseline note's selection rule, unchanged, which selected the high-key
  `james-lovell-portrait` and `mark-lee-portrait` and the low-key `multicolor-aurora` and
  `earthrise-artemis`. The lab re-runs the selection and records `selection.csv`.
- Settings: `--columns 132 --width 1760`, standard charset, logPolar, preserved aspect,
  font size 10, `encodedDisplay8Bit` composition, background `#000000`.
- Decisive mode: `--cell-color-fit per-cell`.
- Control: the default fullColor render on `#000000` (no fit), measured by the same
  instrument in the same run.
- Command, once, at the committed instrument (`5390f1b`):

```bash
xcrun swift run -c release aski lab color fullcolor-baseline --cell-color-fit --output-dir <new-dir>
```

- Every render in the run, including the validation and renderer-fidelity renders, runs
  one at a time on one thread (a concurrent-render pixel fault is under investigation as
  ASKI-112; the instrument has no concurrent path).

## 3. Gated quantities (per decisive image, per-cell mode)

All from the baseline instrument (`FullColorFidelity.measure` and `summarize`) unless
stated.

1. **Light kept**: sum of rendered cell luminance over sum of source cell luminance, in
   `[0.97, 1.03]`.
2. **Mean channel error** at most `4` on the 0–255 scale.
3. **Mean OKLab ΔE** at most `0.02` and **p95 OKLab ΔE** at most `0.05`.
4. **Contrast floor**, read from the grid a consumer gets (lead ruling, 2026-12-07): for
   every non-blank cell (any glyph ink; the solver's `blank` outcome excluded), the stored
   glyph colour (`displayColor`) is at least `0.10` lighter in OKLab L than the stored
   ground (`groundColor`), both sRGB-decoded from the grid's Float components. The grid
   applies no quantisation beyond Float storage, so the tolerance is `1e-6`: a cell
   violates the floor if `L(F) - L(B) < 0.10 - 1e-6`. A non-blank cell with no ground is a
   violation. Gate: zero violations. The grid is produced through
   `convertReportingCellColorFit` with the CLI's settings; the run also checks that this
   grid's render equals the `aski render` PNG pixel for pixel (otherwise INCONCLUSIVE).
5. **Renderer fidelity** (lead ruling, 2026-12-07): the render of that grid matches its
   stored colours. A second render of the same grid with every glyph white and every
   ground black classifies pixels. Only pixels at least one pixel inside their
   render-lattice cell are checked (the lattice edges are fractional and grounds are
   snapped to whole supersampled pixels). With tolerance `t = 1` 8-bit level:
   - mask value 0 (pure ground): each channel within `t` of `255·B_c`;
   - mask value 255 (pure glyph): each channel within `t` of `255·F_c`;
   - any other mask value (antialiased): each channel within `[255·min(F_c, B_c) - t,
     255·max(F_c, B_c) + t]`.
   Gate: zero violations, with at least one checked pixel.

   Tolerance derivation: a cell colour is drawn into an 8-bit context, which rounds each
   encoded component to the nearest level (at most 0.5 level); the 4×4 reduction decodes,
   averages and re-encodes with rounding (at most 0.5 level more for a uniform block).
   Interpretation recorded here: under `encodedDisplay8Bit` Core Graphics blends glyph
   edges in encoded space, so an antialiased pixel is not the linear-light mix of `F` and
   `B` at its coverage, and the edge class is bounded by the two colours rather than
   predicted. The solver accounts for that blend in the cell mean (section 1).

## 4. Reported, not gated

- The same measurements for the flat-ground mode (`--cell-color-fit flat` on `#000000`).
- Outcome shares from the solver: exact, floor-binding (floor held with the mean kept),
  drifted (mean moved), blank; for flat mode also floor-unmet.
- Pixel-measured glyph/ground ΔL from the baseline instrument (glyph pixels: mask above
  0.5 encoded; ground pixels: below 0.1). This reads below the stored pair's ΔL at these
  cell sizes because pixels classed as glyph include antialiased edges mixed toward the
  ground. Synthetic evidence, from `CellColorFitTests.pixelMeasuredContrastIsDilutedByAntialiasing`:
  a uniform grid whose stored pair is exactly at the floor (grey `B` at L 0.5, grey `F` at
  L 0.6) rendered at 132 columns and 1760 px (cells about 13.3 by 29.3 px) measures pixel
  ΔL 0.0797 (`o`), 0.0793 (`#`), 0.0756 (`@`) and 0.0821 (`.`). The stored-pair gate in
  section 3 item 4 is therefore the floor's measure; the pixel ΔL is descriptive.

## 5. Verdict

- **INCONCLUSIVE** if any validation row fails (the lab stops before any corpus render),
  if the control's `#000000` summary rows (all bands, SHA column excluded) do not equal
  the committed baseline's
  ([summary.csv](Results/2026-11-30-aski107-fullcolor-baseline/summary.csv)), or if the
  SPI grid's render does not reproduce the `aski render` PNG.
- **PASS** if every gate in section 3 holds on all four images.
- **FAIL** otherwise. A FAIL is recorded as measured; nothing is retuned, and AC#3 stays
  open.

Validation rows (all must pass): the 18 baseline rows; a floor pair at ΔL 0.12 passes and
one at 0.05 is flagged; the fidelity check finds no violation on a synthetic 132-column
grid of eight glyphs at 1760 px and flags every pure-ground pixel when the grid's grounds
are shifted by 3 levels; the SPI grid reproduces `aski render --cell-color-fit per-cell`
on a synthetic ramp.

The lab writes `verdict.txt` with this rule applied; the verdict note records it.
