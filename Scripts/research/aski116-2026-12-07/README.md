# ASKI-116: fallback noise reuse re-measured

Corrected instrument for the bounded fallback noise-raster cache that ASKI-95
rejected. The rule, the result and their analysis are in the
[research note](../../../docs/Research/2026-12-07-aski116-fallback-noise-reuse-remeasure.md).

## Files

| File | Contents |
| --- | --- |
| [ASKI116FallbackNoiseTimingTests.swift](ASKI116FallbackNoiseTimingTests.swift) | Harness: 24 one-block workloads, disjoint seed streams, asserted cache counts, timed and untimed (parity) modes |
| [probe-control.swift](probe-control.swift), [probe-treatment.swift](probe-treatment.swift) | Copied as `ASKI116CacheProbe.swift`: the control has no cache; the treatment reads the candidate's counters |
| [candidate-treatment.patch](candidate-treatment.patch) | ASKI-95's cache with hit, miss, eviction and bypass counters, its two call sites and its unit tests |
| [run-pairs.sh](run-pairs.sh) | Runs N alternating pairs, one process per run, and checks both binary hashes |
| [analyze.py](analyze.py) | `aa`: A/A noise floor and thresholds; `ct`: the registered verdict |
| [parity-hashes.csv](parity-hashes.csv) | SHA-256 of all 792 untimed outputs; control and treatment files are byte-identical |
| [validation-treatment-counts.csv](validation-treatment-counts.csv), [validation-control-counts.csv](validation-control-counts.csv) | Untimed validation counts and retained bytes |

## Replay

On an Apple-family-6 Mac, build each arm from an export of the instrument commit
into its own directory outside any repository, then run the pairs. Wrap each step
in the machine's gate lock if other work shares the host. Output directories must
be new absolute paths.

```bash
packet=Scripts/research/aski116-2026-12-07
for arm in control treatment; do
  mkdir "$work/$arm" && git archive cf97b1d | tar -x -C "$work/$arm"
  cp "$work/$arm/$packet/ASKI116FallbackNoiseTimingTests.swift" "$work/$arm/Tests/AskiTests/"
  cp "$work/$arm/$packet/probe-$arm.swift" "$work/$arm/Tests/AskiTests/ASKI116CacheProbe.swift"
done
(cd "$work/treatment" && patch -p1 < "$packet/candidate-treatment.patch")
for arm in control treatment; do   # builds; runs only the cheap tests
  xcrun swift test -c release --package-path "$work/$arm" --no-parallel \
    --filter 'ASKI116FallbackNoiseTimingTests|FallbackNoiseCacheTests'
done
# Untimed validation: counts and output parity.
for arm in control treatment; do
  ASKI116_MODE=untimed ASKI116_OUTPUT_DIR="$out/validate" ASKI116_RUN=$arm \
    xcrun swift test -c release --skip-build --package-path "$work/$arm" --no-parallel \
    --filter ASKI116FallbackNoiseTimingTests
done
cmp "$out/validate/control-parity.csv" "$out/validate/treatment-parity.csv"
# A/A pairs, thresholds, then treatment pairs and the verdict.
$packet/run-pairs.sh "$out/aa" 10 "$work/control" "$work/control"
python3 -B $packet/analyze.py aa "$out/aa" aa-paired.csv thresholds.json
$packet/run-pairs.sh "$out/ct" 10 "$work/control" "$work/treatment"
python3 -B $packet/analyze.py ct "$out/ct" thresholds.json ct-paired.csv
```
