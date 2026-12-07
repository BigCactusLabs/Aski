---
title: "ASKI-116 fallback noise reuse re-measured with a corrected instrument"
slug: "2026-12-07-aski116-fallback-noise-reuse-remeasure"
date: "2026-12-07"
status: "active"
subsystem: ["meta"]
summary: "Pre-registered: re-measure ASKI-95's bounded fallback noise-raster cache with disjoint seed streams, one-block workloads that cannot thrash the 16 MiB bound, asserted hit/miss counts and guard thresholds set from an A/A noise floor (F 1.40%, guard +2.80%, benefit -10%). Treatment timing has not run."
next_action: "Run the treatment pairs and read the verdict off the frozen rule."
related_specs: ["docs/Research/2026-11-25-aski95-fallback-noise-reuse.md", "docs/agents/paired-benchmarks.md"]
---

## Question

ASKI-95 rejected a bounded cache of the Core Image fallback's seeded noise
rasters. The cache kept every output byte-identical and cut the 1920×1080
dust+grain same-seed fallback stage by a median 78%, but two changing-seed dust
cases regressed 4.2% and 2.8% against a 2% guard. That
[study](2026-11-25-aski95-fallback-noise-reuse.md) found three instrument flaws
after its pairs ran: the changing-seed streams overlapped across cases, so some
"changing" cases hit the cache; interleaving 512×512 and 1920×1080 workloads
thrashed the 16 MiB bound, so same-seed cases also missed; and the 2% guard sat
below the run-to-run noise, with no inconclusive branch. This study asks the same
product question with those flaws removed: should production adopt the cache?

The fallback runs only where the Metal kernels are unavailable (devices without
Apple GPU family 6, such as A12 iPhones and Intel Macs, or a metallib that fails
to load). Seeds are fixed per `EffectChain` entry and nothing in the library
varies them per frame, so repeated same-seed rendering is the realistic case.

## Pre-registration

Registered in the commit that added this section, and appended verbatim to
ASKI-116's notes before any timing run; the result section records that SHA. The instrument and its validation were committed
first, at `4bdcd65`.

### Instrument

The [study packet](../../Scripts/research/aski116-2026-12-07/README.md) holds the
harness, the two probes, the candidate patch, the pair runner and the analysis.
The candidate is ASKI-95's cache (exact extent and seed as the key, immutable
`CIImage` entries, 16 MiB of retained raster bytes with least-recently-used
eviction, oversized rasters never kept) plus hit, miss, eviction and bypass
counters. The harness runs 24 workloads per process: fallback and Metal paths,
512×512 and 1920×1080, dust, grain and dust+grain chains, same-seed and
changing-seed. The timed operation is the production effect stage only:
`EffectsRenderEngine.runEffectChainSync` on a fixed gradient input, then
`createCGImage` to RGBA8 sRGB.

Corrections against ASKI-95:

- **Disjoint seed streams.** Workload *i* owns seeds in
  [(*i*+1)·2⁴⁰, (*i*+2)·2⁴⁰). Dust and grain entries of one chain get different
  seeds. A changing-seed workload draws a new seed for every entry of every call.
  `seedStreamsAreDisjoint` checks this in every run.
- **No thrashing.** Each workload runs as one block: the cache is emptied, then 3
  warmups and 30 timed calls run back to back. A same-seed workload's working
  set is one raster per entry; the largest, 1920×1080 dust+grain, is
  2 × 8,294,400 = 16,588,800 bytes, inside the 16,777,216-byte bound.
- **Asserted counts.** The treatment run fails unless, for every workload,
  changing-seed hits are 0 and misses equal lookups; same-seed misses equal the
  number of effect entries and evictions are 0; the Metal path makes no lookups;
  and retained bytes never exceed the bound.
- **Retained memory per workload.** Cache-retained bytes at the end of each block
  and their peak are written beside the timings, with `phys_footprint` before
  and after the block (descriptive only).

Validation, untimed (no clock read): both arms ran every workload once;
the 792 output hashes (every call of every workload) were byte-identical between
control and treatment
([hashes](../../Scripts/research/aski116-2026-12-07/parity-hashes.csv)), and the
treatment counts matched the design in every workload
([counts](../../Scripts/research/aski116-2026-12-07/validation-treatment-counts.csv)).
For example, the 1920×1080 dust+grain same-seed block made 66 lookups, 2 misses,
64 hits and no evictions; its changing-seed block made 66 misses, 0 hits and 64
evictions.

### Rule

> ASKI-116 decision rule, registered before any timing run.
> 
> Instrument: Scripts/research/aski116-2026-12-07 at 4bdcd65. Control and treatment test binaries are built once, release configuration, from cf97b1d with the harness copied into Tests/AskiTests (treatment also applies candidate-treatment.patch, the ASKI-95 cache plus hit/miss/eviction counters). AskiTests binary SHA-256: control 4570adc9abd5e110be57c1b98efb3ede739da50f34c4b907bd76925eae6316bd, treatment 6f2015f063d6efe0c0611db3c3ad859b30d700dd905122ed1fc3dac51668fd83. Both runs reuse them with --skip-build; their hashes must not change.
> 
> Workloads: 24 per process: {fallback, metal} x {512x512, 1920x1080} x {dust, grain, dust+grain} x {same-seed, changing-seed}. Each workload is one block: cache emptied, 3 warmup calls, then 30 timed calls of runEffectChainSync + createCGImage. Each workload owns a disjoint seed stream; dust and grain entries get different seeds; changing-seed workloads use a fresh seed for every entry of every call. The treatment run asserts per workload: changing-seed hits = 0 and misses = lookups; same-seed misses = number of entries, evictions = 0; metal lookups = 0; cache-retained bytes <= 16 MiB. Cache-retained bytes (end and peak) and phys_footprint are reported per workload.
> 
> Pairs: run-pairs.sh, each run its own process, pair p runs A then B for odd p and B then A for even p, 10 pairs, under gate-excl. Statistic: per pair and workload, change = (median B - median A) / median A over the 30 timed calls; the workload statistic m is the median of its 10 pair changes.
> 
> A/A first: 10 pairs with the control binary in both slots. Noise floor F = max |m| over the 12 fallback workloads. Thresholds: guard G = max(2%, 2F); benefit Bn = max(10%, 2F). G and Bn are committed before any treatment timing. Treatment: 10 pairs, A = control, B = treatment.
> 
> Verdict (analyze.py):
> - INCONCLUSIVE if 2F > 5%, or the treatment capture is invalid (fewer than 10 complete pairs, a count assertion fails, a binary hash changed). A gate-excl window that reports NOT QUIET is discarded and repeated once in full; a second NOT QUIET makes the result INCONCLUSIVE.
> - REJECT if cache-retained bytes exceed 16 MiB in any treatment workload, or the primary (fallback 1920x1080 dust+grain same-seed) has m > -Bn, or any other fallback workload has m > +G.
> - ADOPT otherwise. Adoption still requires byte-identical outputs, the effect suites, just check and the effects benchmarks to pass without loosened budgets; if any fails, nothing ships.
> Metal workloads are descriptive: the cache is not on that path (asserted zero lookups).

### Why these numbers

- **Ten pairs, alternating order, one process per run.** ASKI-95 used five, and
  single pairs on its unchanged Metal path moved from −43% to +7%; the median of
  ten is less sensitive to one bad run. Each process takes seconds, so ten pairs
  cost little.
- **Thirty timed calls per block, three warmups.** Enough for a stable
  per-process median of a 1–6 ms operation, and the warmups absorb the first
  miss and kernel compilation.
- **Noise floor F.** It is the largest movement of the decision statistic itself
  (the median of ten pair changes) across the twelve fallback workloads when both
  arms run the same binary. It is measured on this host, in the same runner, before
  any treatment timing.
- **Factor 2.** F is one draw of the null, and a treatment comparison carries the
  same noise, so doubling it puts every threshold beyond anything the A/A run
  produced on any workload. Every threshold is therefore above the floor.
- **2% guard floor and 10% benefit floor.** These are ASKI-95's product
  tolerances, kept when the host is quieter than them. A cache that saves less
  than 10% on its best workload does not justify a process-wide table and up to
  16 MiB of retained memory.
- **5% ceiling on 2F.** All-miss rendering happens only when a caller changes
  seeds every frame, which the library never does on its own. A slowdown on that
  path above 5% is a product trade the owner would have to rule on, so a host too
  noisy to resolve 5% cannot support adoption and the result is INCONCLUSIVE.
- **16 MiB bound.** It is the candidate's own limit, sized to hold the two
  1920×1080 rasters of a dust+grain chain.

## Host

Apple M5 Max, 18 cores, 64 GB, macOS 27.2.1 (26B8132), Xcode 27.2 (27B52),
Apple Swift 6.4.2. Release configuration with testable imports
(`xcrun swift test -c release`), on AC power.

## A/A noise floor and frozen thresholds

Ten A/A pairs ran under the exclusive gate lock after the rule commit
`55c13e1358c3016a2849770d5bb03dc1dd061fb9`, with the control binary in both slots
(hash unchanged before and after; the lock reported no contention). Per-workload
medians of the ten pair changes ([A/A pairs](../../Scripts/research/aski116-2026-12-07/aa-paired.csv),
[raw captures](../../Scripts/research/aski116-2026-12-07/aa/)) ranged from −1.00% to +1.40% on the twelve
fallback workloads and from −1.67% to +0.53% on the Metal workloads. Single pairs
moved much further: one 512×512 dust same-seed pair read +63.5%, and the 512×512
Metal dust changing-seed pairs ranged from −57.6% to +51.5%.

From the registered functions ([thresholds](../../Scripts/research/aski116-2026-12-07/thresholds.json)):

| Quantity | Value |
| --- | --- |
| Noise floor F (fallback 1920×1080 dust+grain same-seed) | 1.40% |
| Ceiling check, 2F ≤ 5% | 2.80%, within |
| Guard G = max(2%, 2F) | **+2.80%** |
| Benefit Bn = max(10%, 2F) | **−10.00%** |

These thresholds were committed before any treatment timing.
