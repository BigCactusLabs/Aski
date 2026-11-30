# ASKI-4 2026-11-30: chunked ImageIO GIF join

Packet for [the dated note](../../../docs/Research/2026-11-30-aski4-chunked-gif-join.md).
The [frozen protocol](protocol.json) was committed before any capture.

| File | Contents |
| --- | --- |
| [layout-probe.swift](layout-probe.swift) | ImageIO GIF block dump; [its output](layout-probe-output.txt) |
| [protocol.json](protocol.json) | K sweep, AC#1/AC#2/AC#4 rules, substituted instrument, verdict |
| [run-matrix.sh](run-matrix.sh) | The registered RSS pair matrix, one process per capture |
| [readout.py](readout.py) | Medians, rule checks and verdict from the raw records |

Captured results and the replay command:
[docs/Research/Results/2026-11-30-aski4-chunked-gif-join](../../../docs/Research/Results/2026-11-30-aski4-chunked-gif-join/README.md).
Verdict: INCONCLUSIVE (see the note).

## Reproduce

From the repository root, with no other native job running (this Mac shares one
gate lock):

```sh
xcrun swift Scripts/research/aski4-2026-11-30/layout-probe.swift <new-dir>
xcrun swift build -c release --product aski
Scripts/research/aski4-2026-11-30/run-matrix.sh "$(xcrun swift build -c release --show-bin-path)/aski" <new-evidence-dir>
xcrun swift build --build-tests
ASKI_GIF_CHUNK_PROVIDER_LIFETIME=1 ASKI_GIF_CHUNK_PROVIDER_REPORT=<new-evidence-dir>/provider-lifetime.json \
  xcrun swift test --skip-build --filter AskiChunkedGIFProviderLifetimeTests
ASKI4_COLOUR_REPORT=<new-evidence-dir>/colour-readout.json \
  xcrun swift test --skip-build --filter AskiChunkedGIFWriterTests/recordColourReadout
python3 -I -B Scripts/research/aski4-2026-11-30/readout.py <new-evidence-dir> \
  <new-evidence-dir>/provider-lifetime.json <new-evidence-dir>/colour-readout.json <new-readout-dir>
```

The provider test holds about 1.1 GB of payloads in its control mode at 1,200
frames and aborts above a 4 GiB footprint; the capture command has the same
abort. The probe's output on the recorded host is [layout-probe-output.txt](layout-probe-output.txt).
