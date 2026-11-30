# ASKI-4 2026-11-30 chunked-join results

Raw evidence and readout for [the note](../../2026-11-30-aski4-chunked-gif-join.md),
captured against [the frozen protocol](../../../../Scripts/research/aski4-2026-11-30/protocol.json)
(pre-registration commit 745caa055dec779ed92d2c6b37e0815814e7eddf, 2026-11-30T05:33:13Z;
first capture started 2026-11-30T05:34:05Z).

| File | Contents |
| --- | --- |
| `raw/runs.tsv` | One line per capture: sequence, id, encoder, K, frames, UTC start, exit code |
| `raw/records/*.json` | The 120 `gif-chunk-capture` records (ru_maxrss, sampled phys_footprint, wall time, file size, decoded metadata) |
| `raw/matrix-finished.txt` | UTC time the matrix script finished |
| `raw/provider-lifetime-runs.json` | AC#1 provider lifetime, one entry per run: mode, K, frame count, width, height, bytes per row, sample count, maxLiveCount, maxLiveBytes, the pre-finish sample and the final sample |
| `raw/colour-readout.json` | AC#2 colour readout rows |
| `observations.csv`, `summary.json`, `colour-readout.csv` | Output of `readout.py` on `raw/` |

Reproduce the readout from the committed raw files into a new directory:

```sh
python3 -I -B Scripts/research/aski4-2026-11-30/readout.py \
  docs/Research/Results/2026-11-30-aski4-chunked-gif-join/raw \
  docs/Research/Results/2026-11-30-aski4-chunked-gif-join/raw/provider-lifetime-runs.json \
  docs/Research/Results/2026-11-30-aski4-chunked-gif-join/raw/colour-readout.json \
  <new-dir>
```

A replay on the committed files produced byte-identical `summary.json` and
`observations.csv`.

The full provider-lifetime capture (every append and stage sample, 7,383 samples
over 15 runs) is not committed. It was `provider-lifetime.json`, 1,961,145 bytes,
SHA-256 `f3ce8705cdaa3281f4ad34e8262775a0854d2a3ceafe8a81d1cc260532255fa3`.
The compact file was derived from it without other change, and it is reproducible
with the provider-lifetime test command in the
[packet README](../../../../Scripts/research/aski4-2026-11-30/README.md#reproduce).
`readout.py` accepts either form and gives the same AC#1 table from both.

Host: macOS 27.2.1 (26B8132), Xcode 27.2 (27B52), Apple Swift 6.4.2, Mac17,11,
64 GiB. Release `aski` binary SHA-256
`7659a585e5c95d7d45dc31b449cc738e5c108bd218d072fc7a94b2437b0f4151`, built from 745caa0 (sources identical to 7252ad1). The provider and colour readouts ran
as debug tests built from the same tree. All 120 captures ran inside one machine
gate-lock hold with no other native job of this session; normal desktop activity
continued. Every capture exited 0 and passed its decoded-metadata check; none was
retried or replaced.
