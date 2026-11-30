# ASKI-107 fullColor baseline results (2026-11-30)

Protocol: [ASKI-107 — fullColor tone and colour baseline](../../2026-11-30-aski107-fullcolor-tone-baseline.md).

Captured on the committed instrument at `b0e4ab57d24b713649bab017c6ea8ab8f10b3e28`,
clean tree, one Apple M5 Max, macOS 27.2.1 (26B8132), Xcode 27.2 (27B52),
Swift 6.4.2. Capture exit 0; peak resident memory about 1.6 GB.

Reproduce from a clean checkout:

```bash
xcrun swift run -c release aski lab color fullcolor-baseline --output-dir <new-dir>
```

| File | Contents |
| --- | --- |
| `selection.csv` | every corpus image with colour model, stratum, mean linear luminance, exclusion reason, rank and role |
| `validation.csv` | the 18 instrument validation rows with expected and observed values |
| `summary.csv` | per image x ground: all cells, source-brightness bands and coverage bands |
| `run.json` | settings, composition policy, input and render PNG SHA-256 |
| `capture.log` | the capture's console output (build progress lines removed) |
| `SHA256SUMS` | hashes of the files above |

Per-cell CSVs and render PNGs are written to the output directory and are not
committed; `run.json` records the PNG hashes.
