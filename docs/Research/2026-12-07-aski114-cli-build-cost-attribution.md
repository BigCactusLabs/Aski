---
title: "ASKI-114 clean aski build cost of the lab tree: attribution and one layout option"
slug: 2026-12-07-aski114-cli-build-cost-attribution
date: 2026-12-07
status: complete
subsystem: [meta]
summary: "KEEP. At 5fee570 (M5 Max, Swift 6.4.2, Swift Build pinned) the clean swift build --product aski median is 8.93 s versus 6.81 s for the ASKI-75 lab-free control (+2.12 s, +31.1%), so the frozen 20%-or-15-s rule still fires. The 2.2 GiB peak is the swift-build process, during Swift Build's in-process planning of the six lab modules at the same time; it scales with how many lab modules are planned together (one lab of any size leaves it at the control's ~750 MiB, the five small labs reach 1.88 GiB), not with AskiColorLab's size. The +2.1 s is on the critical path: concurrent lab planning (+0.78 s), AskiColorLab's emit-module before AskiCLI can be planned (+0.89 s), and AskiColorLab's last compile batch before the link. The one option prototyped, merging the five small lab targets into one module, cut the peak to 960 MiB and the clean excess to +1.61 s (+24.0%), which still fires the rule: a miss. No production change; the patch is kept beside the measurements."
related_specs: [docs/Research/2026-11-25-aski75-cli-build-tax.md, Scripts/research/aski114-2026-12-07/README.md, Package.swift, Tools/AskiCLI/AskiCommand.swift]
next_action: "None under ASKI-114. The merge patch stays available if peak build memory becomes a goal of its own; the residual excess is AskiColorLab's own planning, emit-module and compile chain."
---

# ASKI-114 clean `aski` build cost of the lab tree

ASKI-75 found that the unified `aski lab` tree makes the clean debug product build 26.9% slower than a
lab-free control, which fires its frozen rule (more than 20% or 15 seconds, either limit). This task
attributes that cost to modules, tests one layout option that keeps the command surface identical, and
records KEEP or ADOPT. It does not reopen ASKI-70's package-split decision.

Packet, scripts and data: [Scripts/research/aski114-2026-12-07](../../Scripts/research/aski114-2026-12-07/README.md).
The attribution and the option choice with its win criterion were committed (`4631997`) before the
option was built.

## Host and method

- Apple M5 Max (`Mac17,11`), 18 cores, 64 GB; macOS 27.2.1 (26B8132). Apple Swift 6.4.2
  (swiftlang-6.4.2.1.9), swift-driver 1.168.6 through `xcrun swift`; `--build-system swiftbuild`,
  debug, `--force-resolved-versions`, `--product aski`.
- Every arm is an export of commit `5fee570`; control applies the ASKI-75
  [lab-free-control.patch](../../Scripts/research/aski75-2026-11-25/lab-free-control.patch).
  Scratch paths sit in the system temporary directory, not in the repository's `.build`, so absolute
  times differ from ASKI-75; only differences within one run are compared.
- Timed samples use the unchanged ASKI-75 [sample.sh](../../Scripts/research/aski75-2026-11-25/sample.sh)
  and summarizer: one excluded priming round, three interleaved samples per arm, each inside the
  machine-wide build lock. Attribution instruments ran in separate clean builds.
- Shared host. No lock wait reported a machine that was not quiet.

## Baseline at 5fee570

| Class | Control median | Main median | Excess | Peak single process, control / main |
| --- | ---: | ---: | ---: | ---: |
| clean | 6.81 s | 8.93 s | +2.12 s (+31.1%) | 749 / 2186 MiB |
| warm (no-op) | 1.04 s | 1.11 s | +0.07 s (+6.7%) | 150 / 161 MiB |

The rule still fires on the clean class. The release and binary findings of ASKI-75 were not re-measured.

## Attribution (AC#1)

### Peak memory: the build planner, not a compiler

- A process sampler names the largest build process: `swift-build` itself (2,220,240 KiB in main,
  759,408 KiB in control). No `swift-frontend` exceeds 404 MiB (an `Aski` compile batch); no lab
  frontend exceeds 210 MiB.
- Swift Build plans every Swift module inside `swift-build` (swift-driver and libSwiftScan dependency
  scanning in process). A 50 ms RSS timeline of `swift-build` stays near 730 MiB until the last
  AskiToolSupport frontend ends, then climbs to 2,093 MiB within 0.3 s, before any lab frontend starts.
  The trace places exactly that interval at the six concurrent `Planning Swift module AskiXxxLab`
  tasks. The control never exceeds about 745 MiB.
- Import ablations (the control plus a lab's target dependency and `import` line, no adapters; one
  clean build each): one lab of any size, AskiColorLab included, leaves the peak at 749 to 769 MiB. The
  five small labs together reach 1,878 MiB; all six reach 2.2 GiB.

The peak scales with the number of lab modules planned at the same time. AskiColorLab's size does not
drive it, so the ASKI-75 hypothesis that the AskiColorLab frontend owned the peak is wrong.

### Wall time: where the +2.1 s goes

From the trace of a main/control pair run back to back (seconds from the first trace event; the pair
ends at 7.93 s and 5.78 s, +2.15 s):

| Critical-path segment | Main | Control | Adds |
| --- | --- | --- | ---: |
| AskiToolSupport emit-module ends | 4.83 | 4.80 | 0 |
| Six lab modules planned in process at once (longest AskiColorLab) | 4.84 to 5.62 | none | +0.78 |
| Scheduling gap | 5.62 to 5.76 | none | +0.14 |
| AskiColorLab emit-module; AskiCLI cannot be planned before every imported lab module exists | 5.76 to 6.65 | none | +0.89 |
| AskiCLI planning starts | 6.70 | 4.80 | (+1.90 so far) |
| AskiCLI and AskiCLIRunner plan, emit and compile; in main the link also waits for AskiColorLab's last compile batch (ends 7.67) | 6.70 to 7.93 | 4.80 to 5.78 | +0.24 |

- Planning slows when lab modules are planned together: 0.29 to 0.34 s for one lab alone, 0.46 to
  0.59 s for each of five, up to 0.78 s with six.
- AskiColorLab (79 files, 22.6k lines) has the longest emit-module (0.74 to 0.89 s, 0.58 s of it
  declaration type-checking) and the longest compile batch (1.6 s, the Arbiter files with
  `AskiColorLabCommand.swift`). No single file dominates: its compile batches spend 4.9 s of CPU in
  type-checking and 5.4 s in SIL and LLVM, spread across files.
- Ablations: AskiColorLab alone adds 0.95 s to the trace end; the five small labs alone add 0.85 s,
  mostly planning contention. All six add 2.15 s, more than the sum, because the six plans contend.
- Not on the critical path: SDK and Clang module precompilation (108 tasks vs 107; the one extra,
  `LocalAuthentication` for CryptoKit, takes 0.1 s off the path), the `aski` link (0.21 s vs 0.20 s)
  and AskiCLI's lab adapters (emit-module 0.12 s vs 0.10 s).

## Options (AC#2)

Rejected on the attribution, not prototyped: removing or isolating CryptoKit (about 0.1 s, off the
path); splitting AskiColorLab (`AskiColorLabCommand` names every subcommand type, so a split either
chains another plan and emit onto the path or adds a module to the concurrent planning set, which the
ablations show costs time and memory); -Onone whole-module builds of lab targets (removes the early
emit-module AskiCLI waits on, needs `unsafeFlags`). The research leg had already ruled out
`internal import` (SE-0409), package traits (SE-0450) and dynamic linking (link step +0.07 s).

**Option 1: merge the five small lab targets into one module.** AskiMotionLab, AskiVideoLab,
AskiAccessLab, AskiDecolorLab and AskiHDRLab became one target, `AskiSmallLabs`
(`Tools/AskiSmallLabs/<old directory>/`, files moved unchanged). AskiColorLab stays separate. The five
runner executables keep their product names and only change their `import`. AskiCLI, the runners and
31 test files change only `import` lines and the `AskiMotionLab.` / `AskiVideoLab.` qualifiers
([patch](../../Scripts/research/aski114-2026-12-07/option1-merge-small-labs.patch)). The lead allowed
those test edits for the prototype; the golden data is unchanged.

Win criterion, committed before the first timed sample: option 1's clean and warm medians each within
20% and 15 s of the control under the frozen either-limit reading. Peak memory reported, not decisive.

| Arm | Clean median | vs control | Warm median | vs control | Peak single process (clean median) |
| --- | ---: | ---: | ---: | ---: | ---: |
| control | 6.70 s | | 1.04 s | | 749 MiB |
| main | 8.75 s | +2.05 s (+30.6%) | 1.11 s | +6.7% | 2,200 MiB |
| option 1 | 8.31 s | +1.61 s (+24.0%) | 1.07 s | +2.9% | 960 MiB |

Clean samples: control 6.72, 6.70, 6.65; main 8.77, 8.75, 8.71; option 1 8.25, 8.38, 8.31. The
ranges do not overlap.

**Result: miss.** Option 1 removes 0.44 s and 56% of the peak, but its clean excess is still above
20%, so the frozen rule fires.

Surface checks on the prototype (all passed): `swift build` of every product with no warnings;
`swift build --build-tests`; 243 tests in 36 suites (the command-surface golden tests and every
suite of the five merged labs, including their end-to-end runs) passed. For `aski` and the six
historical executables (`AskiColorLab`, `AskiMotionLab`, `AskiVideoLab`, `AskiAccessLab`,
`AskiDecolorLab`, `AskiHDRLab`), 76 captures (`--help`, `--version`,
`--experimental-dump-help`, zsh/bash/fish completion scripts, bare invocation, an unknown flag,
and `aski lab` plus each lab group's help, bare and version output) were byte-identical, exit codes
included, against main built from the same export.

## Verdict (AC#3): KEEP

No production change. Under the frozen rule the lab tree still costs more than 20% of the clean
product build. The one layout change that attacks the measured mechanism misses the time bar, so it
cannot be adopted as a build-time fix. The remaining excess is AskiColorLab's own planning,
emit-module and compile chain (0.95 s alone), and the attribution shows no layout change to it that
keeps the command surface and shortens that chain.

If peak build memory becomes a goal of its own, the merge patch is the measured lever (2.2 GiB to
0.96 GiB). Adopting it would make these docs stale: [tooling](../agents/tooling.md) (lab source
links and the module/runner table), [architecture](../architecture.md) ("six importable lab
modules"), the `justfile` test filters that name `AskiAccessLab`, `AskiDecolorLab` and
`AskiMotionLab` (suite names, which still match, but should be checked), and source links in
research notes and backlog tasks that point into `Tools/Aski{Motion,Video,Access,Decolor,HDR}Lab/`.
[Navigation](../agents/navigation.md) names no lab directory.

## Limitations

- One host, three samples per arm and class; attribution ablations are single builds.
- Builds are short. The 20% bar is about 1.3 s here; the verdict applies the frozen rule, not a
  judgement that 1.6 s matters.
- Peak memory is the largest single process (`/usr/bin/time`) plus a 50 to 100 ms `ps` sampler,
  which can miss short peaks.
- Arms were exports without Git metadata, so `--version` prints `unknown` in both surface captures.
- A first set of ablations edited the wrong dependency list in `Package.swift` and built no lab
  module. It was discarded before use and replaced by the import ablations above.
