---
id: ASKI-116
title: Re-measure fallback noise-image reuse with a corrected instrument
status: To Do
assignee: []
created_date: '2026-11-25T19:10:46Z'
updated_date: '2026-12-07T14:09:03Z'
labels:
  - performance
  - effects
  - research
dependencies:
  - ASKI-95
references:
  - docs/Research/2026-11-25-aski95-fallback-noise-reuse.md
priority: low
ordinal: 117000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Follow-up to ASKI-95, filed at the owner's request on 2026-11-25. ASKI-95's bounded noise-image cache kept all 96 outputs byte-identical and cut the 1920x1080 dust+grain Core Image fallback stage by a median 78.3%, but it was rejected on two changing-seed dust guards (+4.21% and +2.78% against a 2% limit). Those guards were confounded: the 2% limit sat below the measured run-to-run noise, and the changing-seed workloads were not guaranteed to miss the cache. This task re-measures with a corrected instrument and a rule registered before any timing.

Context: the fallback runs only where the Metal kernels are unavailable (devices without Apple GPU family 6, such as A12 iPhones and Intel Macs, or when the metallib fails to load). Seeds are fixed per EffectChain entry, so same-seed reuse is the realistic per-frame case. Replay material: Scripts/research/aski95-2026-11-25/ (harness, candidate-treatment.patch, CSVs) and docs/Research/2026-11-25-aski95-fallback-noise-reuse.md.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A decision rule, including an inconclusive branch, is appended to this task before any timing run
- [ ] #2 Changing-seed workloads use per-case disjoint seed streams so every lookup misses, and same-seed workloads are sized or bounded so the cache does not thrash
- [ ] #3 A/A control pairs establish the noise floor on the measuring host before guard thresholds are fixed, and every threshold sits above that floor
- [ ] #4 Retained bytes are reported per workload alongside the timings
- [ ] #5 The cache is adopted only if the frozen rule passes and the effect suites, just check and the effects benchmarks pass; otherwise the verdict and evidence are recorded in a research note and nothing ships
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
ASKI-116 decision rule, registered before any timing run.

Instrument: Scripts/research/aski116-2026-12-07 at 4bdcd65. Control and treatment test binaries are built once, release configuration, from cf97b1d with the harness copied into Tests/AskiTests (treatment also applies candidate-treatment.patch, the ASKI-95 cache plus hit/miss/eviction counters). AskiTests binary SHA-256: control 4570adc9abd5e110be57c1b98efb3ede739da50f34c4b907bd76925eae6316bd, treatment 6f2015f063d6efe0c0611db3c3ad859b30d700dd905122ed1fc3dac51668fd83. Both runs reuse them with --skip-build; their hashes must not change.

Workloads: 24 per process: {fallback, metal} x {512x512, 1920x1080} x {dust, grain, dust+grain} x {same-seed, changing-seed}. Each workload is one block: cache emptied, 3 warmup calls, then 30 timed calls of runEffectChainSync + createCGImage. Each workload owns a disjoint seed stream; dust and grain entries get different seeds; changing-seed workloads use a fresh seed for every entry of every call. The treatment run asserts per workload: changing-seed hits = 0 and misses = lookups; same-seed misses = number of entries, evictions = 0; metal lookups = 0; cache-retained bytes <= 16 MiB. Cache-retained bytes (end and peak) and phys_footprint are reported per workload.

Pairs: run-pairs.sh, each run its own process, pair p runs A then B for odd p and B then A for even p, 10 pairs, under gate-excl. Statistic: per pair and workload, change = (median B - median A) / median A over the 30 timed calls; the workload statistic m is the median of its 10 pair changes.

A/A first: 10 pairs with the control binary in both slots. Noise floor F = max |m| over the 12 fallback workloads. Thresholds: guard G = max(2%, 2F); benefit Bn = max(10%, 2F). G and Bn are committed before any treatment timing. Treatment: 10 pairs, A = control, B = treatment.

Verdict (analyze.py):
- INCONCLUSIVE if 2F > 5%, or the treatment capture is invalid (fewer than 10 complete pairs, a count assertion fails, a binary hash changed). A gate-excl window that reports NOT QUIET is discarded and repeated once in full; a second NOT QUIET makes the result INCONCLUSIVE.
- REJECT if cache-retained bytes exceed 16 MiB in any treatment workload, or the primary (fallback 1920x1080 dust+grain same-seed) has m > -Bn, or any other fallback workload has m > +G.
- ADOPT otherwise. Adoption still requires byte-identical outputs, the effect suites, just check and the effects benchmarks to pass without loosened budgets; if any fails, nothing ships.
Metal workloads are descriptive: the cache is not on that path (asserted zero lookups).

ASKI-116 result (2026-12-07): REJECT under the frozen rule. Rule commit 55c13e1, A/A thresholds commit 858b10c (F 1.40%, guard +2.80%, benefit -10%). Treatment pairs: primary 1920x1080 dust+grain same-seed -90.13% (pass); all same-seed fallback workloads -81% to -90%; 792 untimed outputs byte-identical; retained bytes <= 16 MiB everywhere; all-miss 512x512 dust changing-seed +7.11% (all ten pairs +5.4% to +16.3%) failed the +2.80% guard. Production unchanged. Note: docs/Research/2026-12-07-aski116-fallback-noise-reuse-remeasure.md; packet: Scripts/research/aski116-2026-12-07/.
<!-- SECTION:NOTES:END -->
