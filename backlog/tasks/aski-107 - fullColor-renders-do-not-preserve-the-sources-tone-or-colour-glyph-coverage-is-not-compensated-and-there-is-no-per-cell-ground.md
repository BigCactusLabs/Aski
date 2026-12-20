---
id: ASKI-107
title: >-
  fullColor renders do not preserve the source's tone or colour: glyph coverage
  is not compensated and there is no per-cell ground
status: To Do
assignee: []
created_date: '2026-11-12T21:48:00Z'
updated_date: '2026-12-20T15:24:29Z'
field_updated_at:
  content: '2026-12-20T15:24:29.703Z'
labels:
  - correctness
  - rendering
  - color
dependencies: []
priority: medium
type: bug
ordinal: 108000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A fullColor render gives each glyph its cell's source colour and draws it on one flat ground. Strokes cover only a fraction of a cell, so the rendered cell's average is mostly the ground, not the source. Measured at 3f6da15 (v0.8.0-55) with 'aski render <photo> --columns 132 --palette fullColor --background #000000 --render-png out.png --width 1760', comparing linear-light cell averages of the PNG against the source on the same grid: a high-key outdoor photo (pale sky, tan rock, dark foreground) keeps 17 percent of the source's light with a mean per-channel cell error of 75 of 255 (sRGB); a landscape canyon photo keeps 13 percent with error 52. A light --background does not help, because glyph density follows source brightness, so a light ground overshoots (256 and 577 percent). The same gap was measured on a downstream site in 2026-09 (glyph-mask slices kept 53 to 58 percent of the photo's light). A downstream consumer worked around it outside Aski: render --palette monochrome as a mask, then compute two flat colours per cell (glyph and ground) by solving, per channel, for the ground value at which strokes plus ground average in linear light to the source cell. That reached a mean error of 0.4 of 255 on the same photo, but the glyph colours are an arbitrary darkened copy of the cell colour and were judged to look wrong, and dark-on-dark cells lose their glyphs, so the choice of glyph/ground pair needs design in Aski rather than a fixed factor. Related, both Done: ASKI-15 (full-colour desaturation), ASKI-3 (grid colour-space semantics). Tone loss in sparse charsets at selection time is ASKI-30; this task is about colour at render time for any charset.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A reproducible measurement (script or test) reports light kept and mean cell error against the source for a fullColor render, on at least one high-key and one low-key corpus image
- [x] #2 Decide and record the approach: coverage-compensated glyph colour on a flat ground, an optional per-cell ground colour (two colours per cell, as terminals do with foreground and background), or both
- [ ] #3 With the chosen option enabled, rendered cell averages match the source within a tolerance frozen before the decisive measurement, without glyphs vanishing into their ground
- [ ] #4 The per-cell colours are available to consumers that draw the grid themselves (grid output or manifest), not only in the PNG renderer
- [ ] #5 Default output is unchanged unless the decision record says otherwise
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-13: audit metadata: labels and priority added to match the other rendering bug tasks. Where the description points at ASKI-30 for the tone question, the open follow-up is ASKI-57 (ASKI-30 is Done/INCONCLUSIVE). Related: ASKI-103, whose composition policy (encoded vs linear-light mixing) affects measured per-cell averages, so AC#1 should fix the composition policy it measures under.

Audit 2026-11-24: correction to the note above: ASKI-57 covers only the blocks selector lift, not the tone question. No open task owns a perceptual reopen of ASKI-30's tone result.

2026-11-24: the perceptual reopen of ASKI-30's tone result is filed as ASKI-113.

2026-11-30 AC#1 measurement: `aski lab color fullcolor-baseline`; protocol and results in docs/Research/2026-11-30-aski107-fullcolor-tone-baseline.md and docs/Research/Results/2026-11-30-aski107-fullcolor-baseline/. Default fullColor at 132 columns, 1760 px: corpus high-key portraits on #000000 keep 18.7% and 16.4% of light (mean channel error 109 and 85 of 255); low-key images keep 6.9% and 12.4%; on #FFFFFF the high-key images reach 148.7% and 266.5%. 18/18 instrument validation rows pass, including four known-wrong cases. These are different photographs from the task's, so the task's 17/13% figures are neither confirmed nor contradicted. Research input for AC#2 (literature leg, 2026-11-30; proposals, not a decision): recommend one solver covering both options: a per-cell two-colour least-squares pair in linear light (d = Cov(alpha,s)/Var(alpha), B = m - k*d, F = m + (1-k)*d, which preserves the cell mean exactly), with a flat-ground mode that pins B. Glyph-colour compensation on one flat ground cannot meet AC#3 on high-key images because a glyph of coverage k only spans a window k wide (no cell reached k = 0.20 in the baseline). Proposed contrast floor OKLab delta-L >= 0.10 between glyph and ground; the value is an inference, no source sets a legibility floor for character art. Owner decisions for AC#2: the approach, and whether the mean or the floor gives way in highlight cells where both cannot hold.

2026-11-30 AC#2 decision (owner delegated the choice to the lead): both options, implemented as one solver. Per cell, solve a glyph colour F and a ground colour B in linear light from the rendered coverage alpha of the picked glyph (d = Cov(alpha,s)/Var(alpha), B = m - k*d, F = m + (1-k)*d), which preserves the cell mean exactly; the flat-ground mode is the same solver with B pinned, for consumers that cannot paint grounds. A glyph-to-ground contrast floor applies, moving F and B apart along the mean-preserving line and clipping at the gamut. Where the floor and the exact mean cannot both hold (bright glyph in a highlight cell, dark glyph in a dark cell), the floor is kept and the mean drifts, because AC#3 forbids glyphs vanishing into their ground. Glyph stays brighter than ground (ASKI-60 killed a global polarity flip). The floor value and the AC#3 tolerances are frozen before the decisive measurement; the research leg's proposals (OKLab delta-L >= 0.10; light kept within 0.97..1.03; mean channel error <= 4/255; mean delta-E <= 0.02, p95 <= 0.05) are the starting point and are inference, not sourced values. Default output stays unchanged (AC#5): the solver is opt-in. Measure with aski lab color fullcolor-baseline.

ASKI-107 run 1 (worker, branch worktree-agent-ade0afa2e6b49ae6b): implementation 5390f1b; frozen rule e5bfb49; decisive serial run at e5bfb49 -> FAIL (james-lovell-portrait light kept 0.924, channel error 6.89, dE 0.0212/p95 0.0628; other three images pass; no floor or fidelity violation). Results 2886064 in docs/Research/Results/2026-12-07-aski107-fullcolor-fit/. AC#3 open pending owner ruling on floor cost.

Run 2 (owner ruling 2026-12-07): FAIL stands; arm demoted to @_spi(AskiResearch) + lab command at d6a53d0, aski render --cell-color-fit removed. Serial decisive rerun at d6a53d0 reproduced summary/gates CSVs (revision column aside) and all 20 render PNG hashes. AC#3 open; promotion needs a new registered rule and decisive run.

2026-12-07 (lead): landed in the batch PR as research code only, per the owner ruling. After independent review the per-cell grounds moved from ASCIICell to the SPI table ASCIIGrid.cellGrounds, so ASCIICell is unchanged (48-byte stride); the fit coverage rasteriser takes RasterDrawLock (ASKI-112). Decisive rerun on the merged tree reproduced the FAIL verdict and all 20 render hashes. The task stays To Do with no acceptance criterion checked for the fit, because nothing was promoted; a new arm needs a new registered rule.
<!-- SECTION:NOTES:END -->
