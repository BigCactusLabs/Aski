# ASKI-62: arbiter v2 stimulus re-freeze hashes

These files let a public clone verify the re-frozen arbiter v2 stimulus bundle. The bundle itself
(51 blinded triplets, 51 sheets, `answers-template.csv`, `key.json` and `manifest.json`) stays
outside the repository; `key.json` stays out until the sitting is scored. The addendum in the
[validation note](../../2026-09-04-aski62-arbiter-v2-validation.md#addendum-2026-11-30-re-freeze-commit)
named the commit before generation.

## Generation

A release build at `11d3f401c7cb97c8c45f29a140e92b733d90bcf0` ran:

```bash
xcrun swift run -c release aski lab color arbiter stimuli \
  --output-dir <bundle-dir> \
  --seed 4242 --columns 80 --oversample 2 --footprint 24
```

The run exited 0 and wrote 207 files: 153 top-level triplet PNGs, 51 PNGs in `sheet/`, a
52-line `answers-template.csv` (header plus 51 pair IDs), `key.json` and `manifest.json`. The
manifest records `aski_git_sha` `11d3f401c7cb97c8c45f29a140e92b733d90bcf0`, protocol and schema
version 2, seed 4242, columns 80, oversample 2, footprint 24, 51 pairs and the six
corpus-qualified sources. The family counts are recorded only in `key.json`, so they were not
checked here.

## Hashes

`SHA256SUMS` lists the SHA-256 of `key.json` (`84c5906cfb0ee0a82a98ed0b5f03699ba1f85b538c38906799c589165c6590e6`), `manifest.json`
(`59b17c0ee97ab9832430059c88ecbe3abbf1761e56323310031cc519f0f02962`), `answers-template.csv` and each of the 51 sheets. To verify a bundle:

```bash
cd <bundle-dir> && shasum -a 256 -c <repo>/docs/Research/Results/2026-11-30-aski62-arbiter-v2-refreeze/SHA256SUMS
```

The 153 triplet PNGs that the VLM leg reads are covered by one digest in `triplets.sha256`:
the SHA-256 of the `shasum -a 256 pair-*.png` listing, run in the bundle directory. Per-file
triplet hashes are not committed. The writer renders one image per arm grid, so the same render
can appear in several pairs, and a published list of equal per-file hashes would show a rater
which pairs share a side or repeat an earlier pair. Each sheet carries its own pair ID, so sheet
hashes do not have this problem.

The manifest is hashed because none of its fields carries arm identity: the writer keeps pair
identity and the family budget in `key.json`. The manifest does record the UTC date and the
`--output-dir` string in its `command` field, so a regeneration matches the manifest hash only
with the same output path on the same UTC date. Every other file depends on neither.

## Reproducibility

A second generation from the same build into a fresh sibling directory matched the first byte for
byte in 206 of 207 files. `manifest.json` differed only in the `command` field's output path.
`reproducibility.txt` records both manifest hashes. The first bundle is the freeze.
