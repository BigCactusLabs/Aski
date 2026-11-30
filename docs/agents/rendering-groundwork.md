# Rendering task groundwork: ASKI-91, ASKI-94, ASKI-95

**Start with the disposition.** ASKI-91's pulse arm is adopted, ASKI-94's
single-draw arm is rejected, and ASKI-95's noise-raster cache is rejected. The proposals
and original verification below preserve each study's contracts; they do not
restart closed work. For the wider batch, use
[research navigation](research.md#performance-groundwork-decisions-already-made).

Initially prepared 2026-10-27 against PR #11, commit
`bbe65fa7ac7942449ce3b40f5df26c06143b32ca`. This is an independent sibling of the
ASKI-93 video candidate, not a stack of unmeasured optimizations. The original
groundwork left production sources, package requirements, goldens and budgets unchanged.

Status 2026-11-13: ASKI-91's pulse-only reuse is adopted. All three overlay
primaries and 93 regression guards pass the frozen five-pair rule, with exact
native parity and unchanged existing budgets. The [complete study](../../Scripts/research/aski91-2026-11-13/README.md)
records the source, release-oracle repair, measurements and limits. Other pattern
optimizations were not combined with the pulse arm.

Status 2026-11-15: ASKI-94's single original-image draw is rejected. It changed
pixels in 239 of 1,161 native cases; the control repeat matched exactly. All 27
control baseline workloads completed. The
[result packet](../../Scripts/research/aski94-2026-11-15/README.md) retains the
rule, rejected patch and evidence.

Status 2026-11-25: ASKI-95's bounded noise-raster cache is rejected. The fallback
ships on devices without Apple GPU family 6, and raster construction was 44% of
the 1920x1080 dust+grain fallback effect stage. The cache kept output exact and
cut that case by 78%, but two all-miss changing-seed dust cases regressed 4.2%
and 2.8% against a 2% guard. The
[result packet](../../Scripts/research/aski95-2026-11-25/README.md) retains the
rule, rejected patch, evidence and the instrument flaws a follow-up must fix.
ASKI-116 (To Do) is that follow-up.

## Delivered and still required

| Task | Executable preparation | Still required before adoption |
| --- | --- | --- |
| ASKI-91 | Exact native/debug/release parity; 24 frame/overlay workloads; adopted local pulse reuse | Complete for the pulse arm; animated-pulse speed is not directly measured by this matrix |
| ASKI-94 | Exact 1,161-case native comparison; 27-workload control baseline; source-derived draw census | Closed as rejected: 239 pixel mismatches; no candidate timing or comparative regression claim |
| ASKI-95 | Forced reduced-route versus stock pixel checks, seed/extent interleaving, concurrency and CI cache-toggle checks; native construction/render timing and paired candidate study | Closed as rejected: exact parity and the primary bar passed, two changing-seed guards failed; product fallback frequency remains unknown |

The original groundwork completed no task. Its Backlog files were not edited
because the CLI was unavailable then; current task records include the later
ASKI-91 and ASKI-94 results. This page records preparation and evidence, not a competing task
tracker. The test names below all contain `Groundwork` or
`PatternFrameWork`, so native checks can select this batch without guessing files.

## ASKI-91: prepare one frame, not a global cache

Start at `PatternEvaluator.ongoingAlpha`, `entranceAlpha`, `radialDistance`,
`ASCIIGrid.applyingOngoingPattern`, and `AnimatedASCIIGrid.grid(at:)`.

The adopted candidate is an invocation-owned pulse multiplier, computed with the
same scalar arithmetic once per frame. Animated frames keep the multiplier in
Double through the entrance product; overlays reuse the clamped Float value.
Completed reveal can be considered
separately from anchor preparation. Keep directional-wave subtraction and sine
operation order: replacing it with a trigonometric identity need not preserve bits.
Do not combine all three ideas into the first measured change.

`PatternFrameWorkContractTests` pins pulse coordinate invariance, directional
arithmetic, neutral multipliers, aesthetic defaults, independent anchor-coordinate
fallback, off-grid origins, reveal endpoints and concurrent evaluation. Its scalar
expressions are independent expectations frozen from the control, not calls into
a second optimized helper. Same-host comparisons are not cross-OS libm goldens.
`PatternGridGroundworkTests` adds ragged rows, metadata and public time normalization.
Its neutral case also checks the existing `alpha * 1` operation on exceptional
Float values; an identity return must not silently redefine that behavior.

Preserve ASKI-18 validation *before* an empty-grid or neutral shortcut. The new
portable tests do not exercise a native public-boundary trap; run the existing
invalid-pattern boundary coverage on the Mac as well. Do not reinterpret a
nonfinite aesthetic value as zero: depth/amplitude use their documented defaults.

The 24 `aski91-` workloads cover 80/192/288 columns: pulse, horizontal and diagonal
wave, two neutral overlays, active/off-grid radial reveal, completed reveal, and a
no-pattern frame control. Overlay grids have `columns / 4` rows. Animation grids
come from the real 800x600 conversion, with cycling disabled. Schedule/conversion
construction is outside timed frame evaluation. These families have different
cell counts; compare matching identities, not an average across families.

## ASKI-94: one image draw through populated row spans

The later registered experiment used the literal populated-cell rectangles,
preserving their fractional coordinates, and still failed exact native parity.
Its [decision and limits](../Research/2026-11-15-aski94-completed-original-fallback.md)
supersede the proposed experiment below. The production path is unchanged.

`ImageRenderer.drawMaskFallbackOverlay` currently draws the original image once
for each admitted cell. A completed mask-ground branch admits every existing cell,
regardless of coverage. It does not paint absent ragged cells. The clip limits the
paintable region; this source inspection does **not** prove that every draw
rasterizes the entire source image.

A bounded first experiment is the completed branch only: construct one rectangle
per nonempty populated row, intersect that region with the existing clip, and draw
the original image once. Keep the canvas sizing rectangle unchanged. Apple's
[`clip(to: [CGRect])`](https://developer.apple.com/documentation/coregraphics/cgcontext/clip(to:)-2eg0)
provides the required region operation. A single bounding rectangle is incorrect
for ragged rows. Row rectangles reduce temporary geometry from cells to rows, but
clipping preparation and fractional-edge behavior still need measurement.

Do not apply this directly to the ordinary overlay: inverse coverage varies per
cell there. Do not promise exact pixels from geometric equivalence alone; removing
adjacent cell clips can alter edge rasterization. Start with an exact comparison
against the retained renderer. Register any proposed tolerance with evidence before
acceptance, not after a failed diff.

The 27 `aski94-` workloads cover 80/160/320 columns, all three image sizing modes,
with/without mask ground, and transparent/solid/character fallback controls.
They use mixed coverage `[0, 0.25, 0.75, 1]`, scale 1 and `columns / 4` rows.
For this exact source matrix, the control's source-level image-draw expectations
are 1,600/6,400/25,600 for grounded cases, and 1,200/4,800/19,200 for overlays.
These are derived call counts, **not executed draw traces or raster-cost results**.
Obtain an exact diagnostic call census outside timing; do not confuse sampled
profiler stacks with an exact invocation counter.

The coverage test samples interiors of `[4, 1, 0, 1, 4]`-length rows under hard/soft
masks, with/without ground, at 1x and 1.25x. Placement has separate fill/fit/stretch
rect expectations. These do not substitute for full boundary-pixel parity. Add
P3, translucent source pixels, partial source alpha, ragged rows longer than the
first, empty-first-row behavior and exact target-width output before adoption;
ASKI-7's merged geometry policy keeps absent cells on the canvas, even with mask
ground; preserve it in any optimization.

## ASKI-95: prove reachability, then consider render-local reuse

This section is the groundwork written before the study; the
[2026-11-25 study](../../Scripts/research/aski95-2026-11-25/README.md) has since
run and rejected its cache candidate (status above).

`FallbackNoiseGroundworkTests` forces
`DeviceCapability.reducedQuality(.metallibUnsupported)` through the actual
`MetallibEffectKernel` fallback dispatch and compares its pixels with the stock
kernel. It covers dust, grain and their combination, repeated/changing seeds,
shifted/fractional extents, intervening dimensions, concurrent seeds, and explicit
`CIContext.cacheIntermediates` settings. It renders RGBA bytes rather than merely
constructing a `CIImage`. The fixtures are small software-rendered contracts;
they neither measure production fallback frequency nor benchmark a GPU context.

The next harness must report three distinct quantities: CPU raster construction,
CI recipe construction (including that raster work), and forced final rendering.
`seededNoise` is private; use a diagnostic source-level probe or native allocation
profile for isolated raster attribution, rather than opening new public API or
calling recipe construction "noise-only timing". A `CIImage` is a deferred recipe
([Apple's processing guide](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/CoreImaging/ci_tasks/ci_tasks.html));
use a synchronous
[`CIContext.render(...toBitmap...)`](https://developer.apple.com/documentation/coreimage/cicontext/render(_:toBitmap:rowBytes:bounds:format:colorSpace:))
to force the measured output. Reuse the context rather than rebuilding it inside
the timed section, and record whether intermediate caching is enabled.

Predeclare 512x512 and 1920x1080, dust/grain/combined, fixed seed and changing seed,
plus normal-Metal controls. Record why fallback was reached on each product host;
forced fallback proves reachability, not its frequency. The first reuse candidate
should share one immutable raster within a dust-plus-grain render, with render-local
lifetime. Only test cross-frame retention if frequency and cost warrant it.

Raster-affecting inputs include dimensions after ceiling, seed/algorithm, format
and color interpretation. An origin-free raster may be reused at different origins
only if translation/cropping is applied anew. A cache of an already-translated
CIImage also needs origin/extent in its identity. The raw RGBA payload is 1 MiB at
512-square and 8,294,400 bytes at 1080p; neither number includes retained CF/CG/CI
objects, allocator overhead or GPU intermediates. Measure total live storage and
RSS. Apple's [`cacheIntermediates`](https://developer.apple.com/documentation/coreimage/cicontextoption/cacheintermediates)
trades memory for repeated-render work; it does not establish reuse of the fresh
CPU-generated raster in this code. No cache is introduced by this groundwork.

## Native verification and measurement

The commands below are useful for regression checks and instrument discovery.
ASKI-91, ASKI-94 and ASKI-95 have completed the decisions above. A replay uses the recorded
study revisions; any new optimization starts from a newly frozen control and rule.

On the recorded Mac, use the normal single build before focused checks, then the
full repository gate. Formatting and parsing alone do not type-check Apple APIs.

```bash
xcrun swift build --build-tests
xcrun swift test --skip-build --no-parallel \
  --filter 'PatternFrameWorkContractTests|PatternGridGroundworkTests|MaskFallbackGroundworkTests|FallbackNoiseGroundworkTests'
just check
```

The ASKI-86 validator is merged on `main`. Use the checked-in
[`Scripts/validate-benchmarks.py`](../../Scripts/validate-benchmarks.py), also
invoked by `just bench`. Freeze the same validator and instruments in both
measurement worktrees and record their commits; do not install the older PR draft.

```bash
python3 -B Scripts/validate-benchmarks.py --filter '^aski91-.*$' \
  --require-metric cpuTotal --require-metric mallocCountTotal --require-metric peakMemoryResident
python3 -B Scripts/validate-benchmarks.py --filter '^aski94-.*$' \
  --require-metric cpuTotal --require-metric mallocCountTotal --require-metric peakMemoryResident
```

Freeze the exact identities from
[`rendering-groundwork-workloads.json`](../../Scripts/research/rendering-groundwork-workloads.json)
into each pair manifest's `expected_workloads` (24 and 27 respectively). Native
inventory must match. These counts initially came from registration source;
the 24 ASKI-91 identities now have complete native captures, while the 27
ASKI-94 identities have one control baseline. ASKI-94 candidate comparison was
vetoed by exact pixel mismatch before any timed pair.
For a new comparison, start both arms from the same frozen base, then alter only
the intended production code in the candidate. Keep fixtures and instruments byte-identical.
Use the [paired readout](paired-benchmarks.md) for at least five adjacent,
order-alternated complete pairs on the same quiet host/toolchain/backend. Report
wall, CPU, allocations, all pairs and noise. Peak RSS is whole-process, including
setup and warmup, not an isolated-phase allocation sum.

Before any optimization measurements, name its affected identities and controls.
A proposed starting bar is at least 5% median paired wall improvement in each named
primary workload, with improving direction in at least 80% of pairs; no reproducible
>3% wall/CPU/allocation/RSS regression in controls. Treat mixed/noisy results as
inconclusive. These are proposed experiment bars, not modified package budgets.
Correctness, public-boundary behavior and lifetime checks are prerequisites.
ASKI-95 used its own registered rule and harness instead; see its result packet.

## Portable evidence and limits

```bash
python3 -B Scripts/research/check-pattern-contracts.py --output-dir /tmp/aski91-pattern-probe-new
```

The runner copies six actual production files and the evaluator contract suite
unchanged into an isolated package, recording their SHA-256 values, compiler
identity and log. Its probe manifest permits Swift 6.2; this does **not** lower
Aski's Swift 6.3+ requirement. No Apple types are replaced with stand-ins.

Initial Linux evidence: nine evaluator tests passed in release mode on Linux x86_64 / Swift
6.2.1, complete strict concurrency and warnings-as-errors. All six changed Swift
files passed format lint with the repository configuration and frontend parsing.
That environment could not run the Apple gate (`just` and Apple frameworks were
absent). On 2026-11-12 the portable probe also passed on arm64 macOS with Apple
Swift 6.4, strict concurrency and warnings-as-errors. Use the native commands
above to validate a particular checkout; PR validation records identify the
tested revision. The 24 ASKI-91 workloads were subsequently measured in the linked
native study. ASKI-94's later native study rejected its candidate on pixel parity
and recorded all 27 control workloads. ASKI-95's native study rejected its cache
candidate; fallback frequency remains unmeasured. The original portable
groundwork alone establishes no allocation reduction or speedup.
