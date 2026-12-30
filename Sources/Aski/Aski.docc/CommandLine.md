# Command-Line Guide

Turn an image into text or PNG, then inspect and record the result without writing an app.

## Requirements and first run

The `aski` executable runs on macOS 15+ and builds with a Swift 6.3+ toolchain selected
through full Xcode. The package uses Apple frameworks; this is not a Linux or Windows CLI.
The commands below run from a source checkout, including before a release tag exists.

```bash
git clone https://github.com/BigCactusLabs/Aski.git
cd Aski
xcrun swift --version
xcrun swift run aski --help
```

The first invocation resolves dependencies and builds the command. Use `xcrun swift`
consistently so a separate Swift installation on `PATH` does not share incompatible
build artifacts with the selected Xcode toolchain.

Try the bundled image:

```bash
mkdir -p /tmp/aski-demo
xcrun swift run -c release aski render \
  docs/Research/Corpus/nasa-occupancy-v1/assets/carina-cosmic-cliffs.jpg \
  --columns 120 \
  --output /tmp/aski-demo/carina.txt \
  --render-png /tmp/aski-demo/carina.png \
  --width 1600
open /tmp/aski-demo/carina.png
```

The remaining recipes use `photo.jpg` and `mask.png` as placeholders for your own files.
Quote paths that contain spaces and choose output paths distinct from your inputs.

## Text, PNG, or both

`render` is the default subcommand. These two commands are equivalent:

```bash
xcrun swift run aski photo.jpg --columns 80
xcrun swift run aski render photo.jpg --columns 80
```

Text goes to standard output unless `--output` names a file. It is a plain glyph grid,
not ANSI-colored terminal output. `--render-png` adds a color image; it does not suppress
the text output. Request both files explicitly:

```bash
xcrun swift run aski render photo.jpg \
  --columns 100 --output photo.txt --render-png photo-ascii.png
```

Use `--output /dev/null` to discard text while keeping `--render-png`. Use
`--output /dev/stdout` to send text to a pipe or redirected standard output. These
text destinations (including symlinks to them) are written directly after the
regular files are prepared and replaced; their device nodes are never replaced.
Stream writes cannot be rolled back if a write fails after sending some bytes.
Other special destinations, including FIFOs, are rejected before any output is
changed. PNG and manifest destinations must be regular files.

`--columns` controls grid detail, not output pixel width. The CLI preserves the source
aspect ratio in PNG output by default; `--no-preserve-aspect` requests the historical
glyph-cell aspect instead. Direct library rendering has a different default, so pass
`preserveSourceAspect: true` explicitly when matching a CLI render. See <doc:Rendering>.

## Algorithm, dither strength, and palette

`--algorithm` selects `logPolar` (the default) or `dotMatrix`. `--coverage` accepts
0...1 and controls Floyd–Steinberg dithering only for `dotMatrix`: 0 (the default)
disables it, and 1 uses full strength. `logPolar` accepts but ignores `--coverage`.
`--palette` selects `fullColor` (the default) or `monochrome`, which uses white
glyph ink. For example:

```bash
xcrun swift run aski render photo.jpg \
  --charset minimal --algorithm dotMatrix --coverage 1 --palette monochrome \
  --render-png glyph-mask.png --write-manifest glyph-mask.json
```

## Blocks, transparent backgrounds, and exact sizes

```bash
xcrun swift run aski render photo.jpg \
  --charset blocks --background clear --render-png blocks.png --width 1600
```

`--background clear` (or `transparent`) creates an alpha-zero PNG ground; omitted,
the background is opaque black. It does not remove glyphs selected for the source's
background. Use a mask for a cutout.

`--width` requires `--render-png` and sets the exact PNG width. Height follows the grid
and aspect choice. It is independent of `--font-size`; without `--width`, the font size
sets the raster scale. Oversized widths or derived heights are rejected rather than
silently written as the library's 1×1 fallback image.

Use `xcrun swift run aski render --help` for accepted character sets, colors, and bounds.
The CLI does not expose every converter policy or effect; use the Swift API for those.
In the measured default `logPolar` sampling regime, `minimal`, `dots`, `diagonal`,
`cross`, and `diamond` render all-blank grids. Use `--algorithm dotMatrix` when glyph
choice should carry the image with those sets; small-source and footprint limitations
are described in <doc:Algorithms>.

## Let a photograph dissolve into type

White mask regions keep the character art. Black regions reveal the fallback, and
intermediate grayscale values create soft coverage.

```bash
xcrun swift run aski render photo.jpg \
  --render-png dissolve.png \
  --mask mask.png \
  --mask-fallback original \
  --mask-fallback-sizing stretch \
  --mask-ground "#080808"
```

The dark ground sits behind active glyphs so source-colored characters do not disappear
into the same photograph. The mask is stretched to the grid; prepare any desired
aspect-fit placement in the mask image itself.

The default fallback is `transparent`, and original-image fallback sizing defaults to
`stretch`. `--mask-fallback solid` requires `--mask-fallback-color`; solid/original
fallbacks and `--mask-ground` also require `--render-png`. `--mask-hard-edges` thresholds
at 0.5, and `--mask-invert` flips coverage afterward. A mask alone works for text,
where coverage below 0.5 becomes spaces. Full semantics: <doc:Masking>.

## Inspect and record

`inspect` uses the same source-thumbnail and conversion path as `render`, without
writing render artifacts. Both apply EXIF orientation and derive the thumbnail budget
from the converter's default `oversample: 2`; small sources are not upscaled. The
report's normalized pixel width and height describe that decoded thumbnail, not the
original file dimensions or output PNG size. Its default is a
human-readable report:

```bash
xcrun swift run aski inspect photo.jpg --columns 80
xcrun swift run aski inspect photo.jpg --format json --output inspection.json
```

To retain a render's settings and artifact metadata:

```bash
xcrun swift run aski render photo.jpg \
  --output photo.txt --render-png photo-ascii.png --width 1600 \
  --write-manifest render.json
```

Inspection JSON and render manifests are versioned and deterministic for the same
checkout, invocation, and input. Consumers must tolerate additive fields. A render
manifest is an **unsigned record**, not proof of image authenticity. It includes input
and output paths as supplied; review it before sharing it publicly.

Schemas and field contracts live in the repository's
[command-line architecture reference](https://github.com/BigCactusLabs/Aski/blob/main/docs/architecture.md#command-line-product).
`--write-manifest` belongs to `render`, not `inspect`.

## Discover CLI commands

Use `metadata` to read command paths, aliases, visible arguments, and replay
product mappings as versioned JSON.

```bash
xcrun swift run aski metadata
```

See the [CLI automation contracts](https://github.com/BigCactusLabs/Aski/blob/main/docs/architecture.md#command-line-product)
for the metadata schema and field definitions.

## Reuse a built executable

Build once, then call the executable in SwiftPM's reported binary directory:

```bash
xcrun swift build -c release --product aski
"$(xcrun swift build -c release --show-bin-path)/aski" --help
```

This does not install a global command. No Homebrew formula or prebuilt download is
required by these instructions. `--version` reports a checkout Git SHA, or `unknown`
when unavailable. It describes Git HEAD in the invocation's working directory, not
the revision that built the executable or a semantic-version release string. For a
relocatable package with recorded build identity, see the repository's
[distribution guide](https://github.com/BigCactusLabs/Aski/blob/main/docs/guides/distribution.md).

## Install with Mint

[Mint](https://github.com/yonaskolb/Mint) can build a tagged release and link an
`aski` command without a checkout. Checked with Mint 0.18.0, Swift 6.4.4, and Aski `v0.8.0`
on an Apple silicon Mac:

```bash
mint install BigCactusLabs/Aski@v0.8.0 aski
aski render photo.jpg --columns 80
```

Add Mint's link directory, `~/.mint/bin` by default, to `PATH` for the second command.
To run the pinned version without linking it:

```bash
mint run BigCactusLabs/Aski@v0.8.0 aski render photo.jpg --columns 80
```

- Mint compiles from source using the `swift` on your `PATH`, so the requirements above
  still apply. It builds every executable product, not only `aski`; allow a minute or more.
- Keep the trailing `aski`. Without it, `mint install` also links the lab executables,
  and `mint run` asks which executable to use.
- The installed binary targets the macOS version of the Mac that built it. Do not copy it
  to a Mac running an older version.
- The linked command and its resource bundle are symlinks into Mint's package directory
  (`~/.mint/packages` by default). Moving or deleting that directory breaks the command;
  use `mint uninstall Aski` to remove it.
- A tagged release can lack commands and options that this guide describes for `main`.

## Explore the lab

```bash
xcrun swift run aski lab --help
xcrun swift run aski lab video --help
xcrun swift run aski lab color --help
```

The lab groups `color`, `motion`, `video`, `accessibility`, `decolor`, and `hdr`
research harnesses. Their availability does not make every experiment a supported
product option. Prefer `aski lab …` to the historical `Aski*Lab` compatibility products.
The [documentation hub](https://github.com/BigCactusLabs/Aski/blob/main/docs/README.md)
lists canonical invocations and evidence.

Shell completions come from the same command tree:

```bash
xcrun swift run aski --generate-completion-script zsh > /tmp/aski-completions.zsh
```

Bash and Fish are also accepted. Install the generated script using your shell's
completion setup; generating it alone does not enable completion.

## When a render does not work

| Symptom | Check |
| --- | --- |
| Toolchain or Apple-framework build error | Confirm full Xcode is selected with `xcode-select -p`, then check `xcrun swift --version`; contributors can run `just doctor --check toolchain`. |
| Missing or unreadable image | Check the path, quoting, permissions, and whether ImageIO can decode the file. |
| Plain-text output has no color | Expected: use `--render-png` or the library's attributed-string renderer. |
| PNG size is surprising | Use `--width` with `--render-png`; columns control the grid, not pixels. |
| Mask or width option is refused | Check the flag dependencies above and the command's `--help`. |
| Same code, different raster snapshot | Compare OS, Xcode, fonts, and render path before treating it as matcher drift. |

The render command uses exit `64` for invalid usage, `66` for unavailable input, and
`70` for runtime failure. Build failures from `swift run` happen before the command and
need not use those codes. Keep standard error when reporting a problem, but remove
private paths and image content before posting it.
