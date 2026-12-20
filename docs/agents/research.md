# Find and extend research

Start with the task and its recorded decision, then open the relevant source.
This page routes investigations; [Backlog](backlog.md) remains the task-status
authority. The decision map below was checked against `main` on 2026-11-30.
Re-read the task before starting work: **Done can mean rejected**, and a research
note marked `complete` does not mean its treatment ships.

## Find the right record

| Question | Read first | Source of truth |
| --- | --- | --- |
| What work is open, and what counts as complete? | [Backlog workflow](backlog.md) | The current branch's `backlog/tasks/` (open) and `backlog/completed/` (finished); use `backlog task view ASKI-NN --plain` |
| Where is the implementation? | [Code navigation](navigation.md), then [architecture](../architecture.md) | `Sources/Aski/`, `Tools/`, `Tests/`, and `Package.swift` |
| Why was a choice made? | [Research index](../Research/README.md), or search the topic below | The dated note and its frozen rule, including retractions and later decisions |
| Where are the measurements? | The note's result links | `docs/Research/Results/` manifests and the study's `Scripts/research/` packet |
| How do I run a new quality experiment? | [Research methodology](research-methodology.md) | The pre-registered rule, exact lattice, independent oracles, and frozen control |
| How do I establish a performance benefit? | [Capture validation](../benchmark-validation.md), then [paired comparisons](paired-benchmarks.md) | Complete native captures and the experiment's rule; a successful capture is not a budget verdict |
| How do I add or maintain a note? | [Research entry conventions](../Research/README.md#when-to-add-an-entry) | Note front matter; regenerate the index with `xcrun swift run BuildResearchIndex` |

Use narrow searches before opening the whole research corpus:

```bash
backlog task list --plain --status "To Do"
backlog task list --plain --status "In Progress"
backlog task view ASKI-95 --plain
rg -n -i 'near.white|orthogonality' docs/Research --glob '*.md' --glob '!**/Results/**'
rg --files Scripts/research | rg 'aski9[0-5]|video-frame-selection'
```

[`index.json`](../Research/index.json) is the generated machine-readable index.
It records notes, corpora, and result manifests; it is not a live task queue.
Keep research provenance and result bytes intact. To change a conclusion, update
the owning note and its front matter, then regenerate the index as required by
the [closing rules](research-methodology.md#closing-the-task).

## Performance groundwork: decisions already made

The ASKI-86–95 batch is no longer an unexecuted roadmap. Use these records before
proposing a repeat. Preserve each study's scope and native-host limitations;
the results do not establish a universal speedup or a general ban on a mechanism.

| Task | Recorded disposition | Evidence / implementation boundary |
| --- | --- | --- |
| ASKI-86 — capture validity | Complete | [Native failure/allocator evidence](../../Scripts/research/aski86-2026-11-13/README.md); `just bench` validates complete exports. ASKI-5 separately owns representative budgets. |
| ASKI-87 — prepared footprint | Adopted with an explicit maintainer exception | [Decision and full replay](../benchmark-validation.md#aski-87-prepared-footprint-candidate). One primary improved 2.10% against its registered 5% bar; the original unmet rule remains recorded. |
| ASKI-88 — brightness pool | Rejected | [Native heap study](../../Scripts/research/aski88-2026-11-13/README.md). Shipping selection keeps full sorting. [Groundwork](brightness-pool-groundwork.md) preserves exact Float-distance and tie contracts. |
| ASKI-89 — histogram storage | Rejected | [Study and source replay](../../Scripts/research/aski89-2026-11-15/README.md). Reduced allocations did not meet every primary speed-benefit bar. |
| ASKI-90 — fixed-palette color reuse | Rejected | [Study](../../Scripts/research/aski90-2026-11-13/README.md). Production retains scalar display-color conversion. |
| ASKI-91 — frame-wide pattern work | Pulse arm adopted | [Study](../../Scripts/research/aski91-2026-11-13/README.md). Overlay primaries passed; animated-pulse parity is established, but the matrix does not directly measure animated-pulse speed. |
| ASKI-92 — shared tile samples | Rejected | [Fresh, decisive study](../../Scripts/research/aski92-2026-11-14/README.md). The shared-sample candidate is absent from production; the independently qualified allocator classifier correction is retained. |
| ASKI-93 — early video selection | Adopted | [Study and contracts](../../Scripts/research/video-frame-selection.md). Explicit `targetFPS` selects before ASCII conversion and reuses grids for duplicate slots. |
| ASKI-94 — one fallback-image draw | Rejected | [Parity veto and control baseline](../../Scripts/research/aski94-2026-11-15/README.md). The candidate changed pixels in 239 of 1,161 cases; no candidate timing verdict followed. |
| ASKI-95 — fallback-noise reuse | Rejected | [Study and replay patch](../../Scripts/research/aski95-2026-11-25/README.md). Output stayed exact and the primary case improved 78%, but two changing-seed guards failed; fallback frequency is unknown. ASKI-116 re-measured it with a corrected instrument and [rejected it again](../Research/2026-12-07-aski116-fallback-noise-reuse-remeasure.md): same-seed workloads were 81–90% faster, but an all-miss 512×512 dust guard regressed +7.1% against +2.8%. |

Closed candidates require a materially new hypothesis and a new frozen rule to
reopen. The reusable comparison tool does not promote a candidate or rewrite the
recorded result.

## Other decision routes

| Area | Current boundary and useful starting points |
| --- | --- |
| Matcher quality and sparse glyph sets | Log-polar remains the default. The [fixed-footprint challenger](../Research/2026-09-04-aski69-render-space-matcher-rule.md) was KILL; the [orthogonality study](../Research/2026-09-27-aski-79-80-orthogonality-fallback.md) records why blank collapse cannot be adjudicated by those per-cell oracles alone. Read tasks ASKI-55, 57, 61, 62, 85, and 113 before defining an arm. |
| Human/VLM arbiter | [Protocol v2](../Research/2026-09-04-aski62-arbiter-v2-protocol.md) and [validation record](../Research/2026-09-04-aski62-arbiter-v2-validation.md). ASKI-62 is To Do and parked by the owner (2026-11-30). On 2026-11-24 the owner retired its private-archive stimuli and the unopened VLM decisions. The stimuli were then re-frozen at public commit `11d3f40` (validation record, addendum of 2026-11-30; verification hashes in the [re-freeze result](../Research/Results/2026-11-30-aski62-arbiter-v2-refreeze/README.md)). The VLM leg and the blinded owner sitting have not started. The owner said the VLM judge pin can be unfixed; a changed judge is a new judge configuration that must pass its own section 5.1 gate, and the owner confirms it before collection. If conversion code changes materially before the sitting, check whether that freeze is still the one to sit. Never mix stimuli, keys or decisions from the two freezes. ASKI-85 waits on v2 validation and registers its own A1 fallback arm; dotMatrix is no longer a scored arm there. |
| Glyph assets and raster drift | [Core Text policy](../Research/2026-09-04-aski51-core-text-drift-policy.md), [contributor snapshot baseline](../../CONTRIBUTING.md#toolchain-and-snapshot-baseline), ASKI-78, and its [rasterizer options note](../Research/2026-11-24-aski78-rasterizer-options.md) (owner decision 2026-11-24: run its staged hash experiment before choosing a mechanism; rendered goldens move to option D, split by render path). Its [AC#1 costing census](../Research/2026-11-30-aski78-shapedata-drift-census.md) (2026-11-30, one host, no verdict) found regenerated vectors change 0 and 1 of 7,752 cells on the frozen-reference blocks row of the two naturals corpora; five sparse sets render all-blank on both sides, so the census cannot see their drift. Committed ShapeData stays the selection control; the unresolved raster policy blocks changes requiring its regeneration. Render-snapshot behavior is host-dependent, not only OS-dependent. |
| Charset extension API | [ASKI-76 decision](../Research/2026-11-15-aski76-charset-boundary.md) and [Character Sets](../../Sources/Aski/Aski.docc/CharacterSets.md). Expert precomputed-array conformances remain supported; `GlyphBank` validates the converter's snapshot. |
| Color, glyph coverage, and compositing | [ASKI-103 composition decision](../Research/2026-11-15-aski103-composition-spaces.md), [ASKI-68 removals](../Research/2026-09-04-aski68-production-experiment-cleanup.md), and ASKI-107. Current source-color rendering does not promise coverage-compensated cell appearance. ASKI-107's [baseline](../Research/2026-11-30-aski107-fullcolor-tone-baseline.md) (`aski lab color fullcolor-baseline`) measures the gap and judges no approach. The task's recorded AC#2 decision is one per-cell two-colour solver with a flat-ground mode; it is implemented as research SPI (`@_spi(AskiResearch) CellColorFit`, off by default) and its decisive measurement was [FAIL](../Research/2026-12-07-aski107-fullcolor-fit-verdict.md), so it is not promoted. The [old color plan](../research-plan.md) is historical rationale, not an implementation queue. |
| Near-white cutoff | [ASKI-108 inspection](../Research/2026-11-14-aski108-near-white-inspection.md) records a visible cliff on the named portrait. That diagnostic did not change the shipping threshold; its proposed opacity-taper arm is ASKI-111, lab work rather than an accepted fix: `aski lab color near-white-taper` and `near-white-taper-packet`, with the read-only research SPI `ASCIIConverter.cellQueryMaximumSampleWeights`. The owner parked ASKI-111 on 2026-11-30 before the blinded review, so no verdict exists. |
| Media preparation and GIF lifetime | ASKI-2 and ASKI-4 are back in To Do after rejected arms: [orientation fidelity experiment](../../Scripts/research/aski2-2026-11-13/README.md), [GIF ownership/RSS experiment](../../Scripts/research/aski4-2026-11-13/README.md). Removing an application array did not establish bounded ImageIO lifetime. The 2026-11-30 ASKI-4 arm ([chunked-join note](../Research/2026-11-30-aski4-chunked-gif-join.md), lab-only `aski lab motion gif-chunk-capture`) is **INCONCLUSIVE**: live bitmaps stayed `<= K + 1` and substituted `ru_maxrss` growth passed at K = 4, 8, and 16 against a +1.23 GB control, but the registered per-frame colour rule failed on 1–5 opaque-pixel transparent frames, identical-frame files were 37–530x larger, and frozen benchmark / iOS confirmation are owed before promotion. |
| Animation, reveal, and tone experiments | Read ASKI-10, 11, 45/45.1/45.2, 58, 59, and 96 through [Backlog](backlog.md). ASKI-12 (chroma-gated OKLCH interpolation) was archived on 2026-11-24 because production has no colour ramp or blend for it to change. [Rendering groundwork](rendering-groundwork.md) supplies exact pattern/mask contracts. These tasks are separate from the adopted pulse reuse. |

## Preserve the boundaries

- `ASKI-NN` is the current task sequence. Historical `ASTSK-NN` identifiers refer
  to a different private tracker; the numbers are unrelated.
- History before v0.7.0 may refer to unavailable private commits and PRs. Later
  public study links are usable. Check the recorded source revision before replay.
- `VesperPreset` and `aski lab preset` were retired. New experiments use the
  package-only [frozen render reference](research-methodology.md#frozen-render-reference)
  or an explicit recipe; dated Vesper evidence is retained without relabeling it.
- A passing synthetic, portable, or parsing check does not validate native
  rendering, media behavior, allocation lifetime, or `just check`. Record what
  actually ran and the exact revision; see [validation](validation.md).
- Preserve rejected source patches and measured artifacts in their study packet.
  Do not restore removed production options merely to make an old plan executable.

For runnable products and the lab/replay boundary, use the
[tool inventory](tooling.md). For standing experimental rules, use
[research methodology](research-methodology.md).
