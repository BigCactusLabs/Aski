# ASKI-114 - attribution of the clean `aski` build cost of the lab tree (2026-12-07)

Study packet for ASKI-114. Follows
[ASKI-75](../../../docs/Research/2026-11-25-aski75-cli-build-tax.md) and reuses its sampler
([sample.sh](../aski75-2026-11-25/sample.sh)), summarizer and
[lab-free-control.patch](../aski75-2026-11-25/lab-free-control.patch) unchanged. The result note is
[2026-12-07-aski114-cli-build-cost-attribution](../../../docs/Research/2026-12-07-aski114-cli-build-cost-attribution.md).

This README section was committed before any option was built. The option section below records
the choice and the win criterion that were fixed before the option's first timed sample.

## Host, toolchain, arms

- Host: Apple M5 Max (`Mac17,11`), 18 cores, 64 GB; macOS 27.2.1 (26B8132); arm64. Shared host;
  every timed or instrumented build ran inside the machine-wide build lock after other Swift
  builds had drained.
- Toolchain: Apple Swift 6.4.2 (swiftlang-6.4.2.1.9, clang-2100.4.1.1), swift-driver 1.168.6,
  invoked as `xcrun swift`. Backend pinned with `--build-system swiftbuild`; debug;
  `--force-resolved-versions`; `--product aski`.
- Commit: `5fee570` for every arm. Each arm is a `git archive` export of that commit into its own
  directory under `$TMPDIR` (not a git checkout), so every scratch path is under `$TMPDIR`.
  ASKI-75 built inside the repository's `.build`; absolute times are therefore not comparable
  across the two studies, only arm-to-arm differences within one.
- **main**: the export as is. **control**: the export with the ASKI-75 lab-free patch applied.

## Step 1: baseline at 5fee570 (sample.sh, frozen ASKI-75 protocol)

Order p0 control, p0 main (excluded), then control, main, main, control, control, main.
Data: [baseline-samples.tsv](data/baseline-samples.tsv), [summary](data/baseline-summary.txt).

| Class | Control median (s) | Main median (s) | Excess | Max single-process RSS, control / main |
| --- | ---: | ---: | ---: | ---: |
| clean | 6.81 | 8.93 | +2.12 s (+31.1%) | 749 / 2186 MiB |
| warm | 1.04 | 1.11 | +0.07 s (+6.7%) | 150 / 161 MiB |
| link-only | 1.24 | 1.31 | +0.07 s | 297 / 335 MiB |

Frozen rule (20% or 15 s, either fires): **INVESTIGATE** still holds at 5fee570.

## Step 2: attribution (AC#1)

Instruments, each in its own clean build, never mixed with the timed samples:
[attrib.sh](attrib.sh) (trace events, `-stats-output-dir`, process sampler [pssample.pl](pssample.pl)),
[timeline-build.sh](timeline-build.sh) (trace plus a 50 ms swift-build RSS timeline,
[timeline.pl](timeline.pl)), [make-import-variant.sh](make-import-variant.sh) (import ablations),
[trace_modules.py](trace_modules.py) and [stats_modules.py](stats_modules.py) (summaries).

### The 2.2 GiB process is `swift-build`, not a compiler

- Process sampler ([ps-peaks-main.tsv](data/ps-peaks-main.tsv), [control](data/ps-peaks-control.tsv)):
  the largest build process is `swift-build` itself, 2,220,240 KiB in main and 759,408 KiB in
  control. The largest `swift-frontend` in main is an `Aski` compile batch at 404 MiB; no lab
  frontend exceeds 210 MiB (`-stats-output-dir` peak footprint: AskiColorLab emit-module 206 MiB,
  largest AskiColorLab compile batch 198 MiB; [stats-by-module.csv](data/stats-by-module.csv)).
- Swift Build plans each Swift module in process (swift-driver plus libSwiftScan dependency
  scanning inside `swift-build`). The RSS timeline ([timeline-main.tsv](data/timeline-main.tsv))
  shows `swift-build` at about 730 MiB when the last AskiToolSupport frontend ends, then 1,431,
  1,656 and 2,093 MiB in the next 0.3 s, before any lab frontend starts; it stays near 1.83 GiB
  to the end. The trace places exactly this interval at the six concurrent
  `Planning Swift module AskiXxxLab` tasks. The control timeline never exceeds about 745 MiB.
- The in-process planning records of `-stats-output-dir` agree: their process peak footprint is
  505 MiB through AskiToolSupport's planning and 1,350 MiB from the six lab plans on.
- Import ablations (control plus `import` and target dependency only, no adapters; single clean
  build each, [single-build-times.tsv](data/single-build-times.tsv)): one lab of any size leaves the
  peak at the control level (AskiColorLab alone 769 MiB; each small lab alone 749 to 760 MiB);
  the five small labs together reach 1,878 MiB; all six reach 2.2 GiB. **The peak scales with the
  number of lab modules planned at the same time, not with AskiColorLab's size.**

### Where the +2.1 s goes (critical path, trace of the main/control rerun pair)

[trace-by-module.csv](data/trace-by-module.csv), labels `main-rerun` and `control-rerun`.
Times are seconds from the first trace event; this pair ends at 7.93 s (main) and 5.78 s
(control), a +2.15 s difference.

| Segment on the critical path | Main | Control | Adds |
| --- | --- | --- | ---: |
| AskiToolSupport emit-module ends | 4.83 | 4.80 | 0 |
| six lab modules planned in process, concurrently (longest: AskiColorLab) | 4.84-5.62 | none | +0.78 |
| scheduling gap | 5.62-5.76 | none | +0.14 |
| AskiColorLab emit-module (AskiCLI cannot be planned until every imported lab is emitted) | 5.76-6.65 | none | +0.89 |
| AskiCLI planning starts | 6.70 | 4.80 | (+1.90 so far) |
| AskiCLI to final link: AskiCLI and AskiCLIRunner plan/emit/compile; in main the link also waits for the last AskiColorLab compile batch (ends 7.67) | 6.70-7.93 | 4.80-5.78 | +0.24 |

- Planning is slower under concurrency: each lab plan takes 0.29 to 0.34 s when it is the only
  lab, 0.46 to 0.59 s with five, 0.50 to 0.78 s with six.
- AskiColorLab (79 files, 22.6k lines) owns the longest emit-module (0.74 to 0.89 s; 0.58 s of it
  is declaration type-checking) and the longest compile batch (1.6 s:
  ArbiterScore, ArbiterStatistics, ArbiterStimuli, ArbiterSubcommands, AskiColorLabCommand).
  No single file dominates: its 18 compile batches spend 4.9 s in type-checking and 5.4 s in
  SIL/LLVM across all files.
- Import ablations, single samples, same shape: AskiColorLab alone adds 0.95 s to the trace end
  (plan 0.34 + emit 0.74 before AskiCLI can plan); the five small labs alone add 0.85 s (planning
  contention 0.46 to 0.59 s plus emits of 0.13 to 0.27 s). Together they add 2.15 s, more than the
  sum, because the six plans contend.
- Not on the critical path: SDK and Clang module precompilation (108 tasks in main, 107 in control;
  the only extra one is `LocalAuthentication`, pulled in by CryptoKit, 0.1 s off the path),
  the link of `aski` itself (0.21 s vs 0.20 s), and AskiCLI's own adapters (emit 0.12 s vs 0.10 s).

### Invalid first ablation (discarded, kept for the record)

A first set of dependency-only ablations edited the first `"AskiToolSupport",` dependency list in
`Package.swift` (not AskiCLI's), so no lab module was built in them. Their results were discarded
before being used; the corrected import ablations above replaced them. Its main and control
timeline builds were unaffected and are the `*-rerun` rows.

## Option choice (AC#2), fixed before any option was built

Rejected on the attribution, not prototyped:

- **Remove or isolate CryptoKit** (research option B): its only cost is the `LocalAuthentication`
  Clang module, about 0.1 s and off the critical path. Cannot reach the rule.
- **Split AskiColorLab** (option A): `AskiColorLabCommand` names every subcommand type, so any split
  either chains modules (another plan plus emit on the critical path) or adds a sibling module to the
  concurrent planning set, which the ablations show raises the peak and the planning time.
- **-Onone WMO for lab targets** (option C): one job per module removes the separate emit-module
  that lets AskiCLI plan early, which lengthens the critical path; it needs `unsafeFlags`.
- `internal import`, package traits and dynamic linking: rejected by the research leg (SE-0409,
  SE-0450, link step +0.07 s).

**Option 1 (the only option prototyped): merge the five small lab targets** (AskiMotionLab,
AskiVideoLab, AskiAccessLab, AskiDecolorLab, AskiHDRLab) into one module. It attacks the measured
mechanism: six concurrent in-process plans become two. AskiColorLab stays separate. The command
tree, the five historical runner executables and their product names stay; only `import` lines and
module qualifiers change. A second option was not chosen: the remaining excess after a merge is
AskiColorLab's own chain (0.95 s alone), and every layout change to it is rejected above.

Win criterion for option 1, fixed before its first timed sample (frozen ASKI-75 rule and reading):
sample.sh, arms control, main and option 1 at 5fee570, one excluded priming round then three
interleaved samples per arm. **Win** when option 1's clean and warm medians each exceed the control
median by no more than 20% and no more than 15 s (the "either limit fires" reading does not fire).
Any firing is a miss, recorded as a miss. The peak single-process RSS (median of the clean samples,
and which process it is) is reported for each arm as attribution only; it does not decide the
verdict. Prediction written before measuring: clean excess about +1.0 to +1.3 s, peak about
1.0 GiB, so the time verdict is uncertain.

## Option 1 result (measured after the section above was committed)

Run: [option1-samples.tsv](data/option1-samples.tsv), summaries in
[option1-summary.txt](data/option1-summary.txt) (option 1 is relabelled `main` for the unchanged
summarizer), binaries in [option1-binaries.tsv](data/option1-binaries.tsv). Arms `arm2main`,
`arm2ctrl`, `arm2opt1` (equal-length names, one parent). Order: p0 control, main, option 1
(excluded); s1 control, main, option 1; s2 option 1, main, control; s3 main, control, option 1.

| Arm | Clean median | Excess | Warm median | Excess | Peak (clean median) |
| --- | ---: | ---: | ---: | ---: | ---: |
| control | 6.70 s | | 1.04 s | | 749 MiB |
| main | 8.75 s | +2.05 s (+30.6%) | 1.11 s | +0.07 s (+6.7%) | 2,200 MiB |
| option 1 | 8.31 s | +1.61 s (+24.0%) | 1.07 s | +0.03 s (+2.9%) | 960 MiB |

**Miss** under the pre-registered criterion (clean +24.0% fires the 20% limit). Verdict KEEP.

Patch: [option1-merge-small-labs.patch](option1-merge-small-labs.patch) (`git apply` at `5fee570`;
moves the five directories under `Tools/AskiSmallLabs/`). Surface evidence:
[option1-surface-hashes.tsv](data/option1-surface-hashes.tsv) (76 captures from `aski` and the six
historical executables, SHA-256 of main and option 1, all equal) and
[option1-lab-tests.txt](data/option1-lab-tests.txt) (243 tests in 36 suites passed on the prototype:
command-surface golden tests plus every suite of the merged labs).
