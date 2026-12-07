# ASKI-107 per-cell fullColor fit results (2026-12-07)

Rule: [pre-registered verdict rule](../../2026-12-07-aski107-fullcolor-fit-rule.md), committed
at `e5bfb49` before this run. Verdict: [FAIL](../../2026-12-07-aski107-fullcolor-fit-verdict.md).

Captured once on the committed instrument at `e5bfb49415b6065d8af7ec9f5ffcbb2f3c1785ba`,
clean tree, one Apple M5 Max, macOS 27.2.1 (26B8132), Xcode 27.2 (27B52), Swift 6.4.2.
Capture exit 0. Every render ran one at a time on one thread.

Reproduce from a clean checkout at that commit:

```bash
xcrun swift run -c release aski lab color fullcolor-baseline --cell-color-fit --output-dir <new-dir>
```

| File | Contents |
| --- | --- |
| `gates.csv` | per image: control and fit light kept, the gated quantities, fidelity pixel counts, outcome shares, pixel-measured ΔL, flat-mode figures, pass flags |
| `summary.csv` | per image x render (`black` control, `fit-per-cell`, `fit-flat-black`): all cells, source-brightness bands and coverage bands |
| `selection.csv` | the baseline selection, re-run |
| `validation.csv` | the 18 baseline rows and the 5 fit rows with expected and observed values |
| `run.json` | settings, composition policy, input and render PNG SHA-256, render scheduling |
| `verdict.txt` | the rule applied by the lab |
| `capture.log` | the capture's console output (build progress lines removed) |
| `comparison-high-key-james-lovell-portrait-default-vs-fit.png` | default fullColor on `#000000` (left) and `--cell-color-fit per-cell` (right), downscaled to half size |
| `comparison-low-key-earthrise-artemis-default-vs-fit.png` | the same pair for a low-key image, half size |
| `SHA256SUMS` | hashes of the files above |

Per-cell CSVs and full-size render PNGs are written to the output directory and are not
committed; `run.json` records the PNG hashes. The comparison images were assembled from
those PNGs (side by side, 16 px grey gap, Lanczos half-size).
