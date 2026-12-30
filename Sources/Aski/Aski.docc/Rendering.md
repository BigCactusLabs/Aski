# Rendering

Turn an ``ASCIIGrid`` into plain text, an attributed string, or a `CGImage`.

## Overview

Conversion and rendering are separate stages: an ``ASCIIConverter`` produces an ``ASCIIGrid``, and the grid renders itself. All three renderers are methods on ``ASCIIGrid``, so one conversion can feed any number of output formats. Each renderer honors the grid's mask state (per-cell `coverage` and the grid's ``MaskFallback``) in a way appropriate to its medium.

Manually constructed grids can have rows of different lengths. ``ASCIIGrid/columns``
is the widest row, and ``ASCIIGrid/rows`` counts all supplied rows, including empty
ones. Images allocate that rectangular canvas; plain and attributed text keep the
supplied row lengths without padding. Missing cells add no glyph, mask ground, or
fallback paint. Mask composition keeps the canvas background at those positions,
including clipping any color-overlay or per-character effect spill at the missing
cell boundary. Lighting and whole-image effects run afterward and can change those
pixels. A supplied cell with zero coverage still uses its configured fallback.
Converter-produced grids are rectangular.

## Plain text

``ASCIIGrid/renderPlainText()`` emits a newline-separated `String` — no color, glyphs only.

```swift
let grid = DefaultConverter().convert(image, columns: 80)
print(grid.renderPlainText())
```

Masking degrades to text semantics: a cell with `coverage >= 0.5` prints its character; below that the renderer prints the fallback's text-replacement character, or a space when the fallback has none.

``ASCIIGrid/maskGroundColor`` is raster-only. Plain-text output ignores it and remains identical for grids that differ only by that field.

## Attributed string

``ASCIIGrid/renderAttributedString()`` produces a Foundation `AttributedString` with per-cell foreground colors, suitable for `Text(_:)` in SwiftUI or a text view. Consecutive cells with identical color and alpha are batched into a single attributed run for efficiency. Colors are vended as `UIColor`/`NSColor` in the grid's ``RenderColorSpace`` (sRGB or Display P3).

Masked cells (`coverage < 0.5`) render the fallback character when the fallback is `.character`, with alpha scaled by the cell's inverse coverage; other fallbacks degrade to a space.

Attributed-string output also ignores ``ASCIIGrid/maskGroundColor`` and remains identical for grids that differ only by that field.

## Image

``ASCIIGrid/renderImage(font:backgroundColor:scale:preserveSourceAspect:)`` draws the grid into an 8-bit `CGImage` with Core Text.

```swift
let rendered = grid.renderImage(
    font: .system(size: 12),
    backgroundColor: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
    scale: 2   // @2x output
)
```

- `font` is an ``ASCIIFont`` — a monospaced font whose point size sets the glyph cell: cells are `pointSize * 0.6` wide and `pointSize * 1.2` tall by default.
- `preserveSourceAspect: true` uses the `.wide` source-sampling ratio of 2.2 for cell height over width, matching the default converter and CLI up to grid/pixel rounding. The grid does not retain its original source dimensions or sampling shape, so this flag does not infer `.square` or `.tall` geometry. The default `false` uses a 2.0 glyph aspect.
- Braille cells (U+2800–U+28FF) are rasterized programmatically — no braille-capable font needs to be bundled.
- Mask fallbacks draw as an underlay: `.solid`, `.originalImage` (with `stretch`/`fill`/`fit` sizing), and `.character` fallbacks are painted per cell at inverse-coverage alpha before the visible glyphs.

### Color interpretation

Cell `displayColor` values are encoded sRGB or Display P3 components, as declared by
the grid's ``RenderColorSpace``. ASCII, tile, and effects rendering use that source
space, including when the composition policy blends in linear light.
``AskiRenderEngine`` converts cell colors when its output gamut differs from the
grid's gamut. Out-of-gamut components are clipped after conversion, which can shift
hue for saturated colors. Changing
the engine's output space does not merely relabel the cell components.

The ASKI-3 correction changes raster colors that were previously interpreted as
Generic RGB. Public signatures, glyph choices, and attributed-string colors are
unchanged. When upgrading, review saved render references and remove any manual
palette compensation for the old raster output. Use explicitly tagged `CGColor`
values for backgrounds, mask fallbacks, and ground colors when exact color intent
matters.

Solid mask fallback and mask ground colors follow the same rule on every raster
path: the `CGColor` is interpreted in its declared color space and color-matched
into the grid's gamut, including Generic RGB colors from
`CGColor(red:green:blue:alpha:)`. Engine gamut adaptation converts them from that
declared space. For the old literal meaning on effects, async, and engine paths,
tag the components with the grid's space. See <doc:Masking>.

### Composition spaces

``RenderCompositionPolicy`` selects the Core Graphics raster space of an ASCII
grid. It does not select one working space for the entire effects pipeline.
The default ``RenderCompositionPolicy/encodedDisplay8Bit`` blends direct glyphs
and no-ground fallbacks in encoded values. The opt-in
``RenderCompositionPolicy/extendedLinearPerGamut`` uses the grid gamut's linear
space for that raster stage.

Effects, async, and engine paths rasterize glyphs onto clear, then compose them
over the background with an explicitly linear-light Core Image source-over
operation. Glyph edge blending therefore remains linear on those paths under
either grid policy, including when a returned `CIImage` is evaluated by an
encoded consumer context. Target-width rendering also has its separate
linear-light reduction stage, described below.

Soft-mask branch selection is a different operation. Renders with a positive
mask ground use Core Image, and returned `CIImage` graphs defer that mask blend
to the caller's context. See <doc:Masking> for the route table. Tile grids have
no composition-policy setting; their Core Graphics raster is encoded.

For exact comparisons, keep the render path, grid policy, and CI consumer context
fixed. Selecting the linear ASCII policy does not promise byte-identical output
from every route. These are the existing rendering semantics; documenting them
does not change defaults or saved render baselines.

### Exact pixel width

For the measured monochrome monospaced fonts, effective pixel size follows
`pointSize × scale`: equal products produced equal pixels in the recorded Courier
Prime and Menlo comparison. The
[font-size study](https://github.com/BigCactusLabs/Aski/blob/main/docs/Research/2026-09-01-issue33-target-size-render-and-lossless-webp.md)
records the six comparisons and host. This does not establish equivalence for every
font or raster environment.

``ASCIIGrid/renderImage(font:backgroundColor:targetPixelWidth:preserveSourceAspect:)`` sets the pixel width directly and derives the scale as `targetPixelWidth / (columns × pointSize × 0.6)`. The height follows the grid's glyph geometry; the width is never rounded.

The target-width path renders at four times the target size with subpixel glyph positioning enabled, then reduces every 4×4 block in linear light into the grid's render colour space. Under the default ``RenderCompositionPolicy/encodedDisplay8Bit`` that is an sRGB-decoded, alpha-premultiplied box average, re-encoded; under ``RenderCompositionPolicy/extendedLinearPerGamut`` the supersampled bitmap is already linear-tagged and is averaged with no transfer conversion. The direct single-pass arm lost the ASKI-63 gate on mean absolute error against an 8× reference and stays reachable only through the research SPI.

Because the public path draws at 4×, `targetPixelWidth` is bound by ``ASCIIGrid/maxTargetPixelWidth`` (a quarter of the renderer's pixel-extent ceiling) and the derived height by the same value. Out-of-range geometry returns the 1×1 fallback image, as the scale renderer does; `aski render --width` validates against the same constant and refuses to write a fallback image or a manifest for one.

Color fonts and fonts with optical-size axes are out of scope for this claim.

The <doc:Duotone> recipe and the video/GIF round-trip carriers use this image renderer; see <doc:Video>.

An extended-range (HDR) sibling of `renderImage` exists behind `@_spi(AskiResearch)`; see <doc:HDRRendering>.

### Concurrent rendering

You can render from several threads or tasks at once. Core Graphics corrupts pixels when
several threads draw antialiased or translucent content into separate bitmap contexts at the
same time, so Aski holds one process-wide lock while it draws glyphs, braille dots, mask
fallbacks, tiles and tile coverage, and while the `RasterizedCharacterSet` initialiser
rasterises its glyphs. Concurrent renders therefore return the same bytes as
serial ones, but that drawing step runs one render at a time across the process. Conversion,
Core Image effects and encoding are not serialised.

The lock covers only Aski's own drawing. If your app draws translucent or antialiased content
with Core Graphics or Core Text on another thread while Aski renders, either output can still
be corrupted on an affected release; in Aski's measurement, translucent text drawn beside Aski
renders changed about 2% of them. Keep such drawing off the threads that render with Aski at
the same moment, or serialise it with your renders.

A synchronous `renderImage` call without composition, lighting or effects draws an
`.originalImage` mask fallback from a copy in memory Aski owns, made once per render before the
lock is taken. Work the image puts off until it is drawn, such as a first ImageIO decode, a Core
Image render or a data-provider callback, therefore does not hold up other renders, and a data
provider may itself render with Aski. If the copy cannot be made, the render returns the 1×1
fallback image.

Renders composed by Core Image (async rendering, `renderCIImage`, a composition, lighting or effects, masked
mosaic tiles, and tiles with a mask ground color) do not make that copy: Core Image reads the
fallback outside the lock, from a decoded copy if ImageIO created the image and the copy can
reproduce it, otherwise from your image itself.

The direct copy lasts for one render and has a cost. For the layouts ImageIO and `CGContext`
normally produce (8-bit gray; 8-bit RGB with or without alpha; some 8-bit indexed RGB, described
below; 16-bit little-endian RGB; 10-bit RGB as HEIC decodes it), with no mask and no decode array,
it holds the decoded image at full size, including any other bytes its data provider serves, and
keeps the pixels of a direct draw. For anything else (a stencil, a masked or color-keyed image, an
image with a decode array, any other indexed image, a 1-, 2- or 4-bit, 16-bit big-endian or
floating-point image, or a JPEG drawn smaller than its size) it is a bitmap the size of the output,
drawn once. No copy is made when a mask ground color is set and a hard-edged mask covers every
cell, because the fallback is then not visible. Each render of an undecoded image can decode it
again, so decode it once yourself when you render it many times.

An 8-bit indexed RGB image is copied when it is the image ImageIO decoded, such as an opaque
palette PNG. One made in memory is copied only when its rows are exactly as wide as its pixels;
with padded rows it is drawn once at the output's size. So is the image that
`CGImage.cropping(to:)` returns for part of an ImageIO image.

The output-sized bitmap can differ from a direct draw by a few levels at antialiased edges and
in translucent pixels, and by more at hard color steps when it enlarges the image: up to 63 of
255 for random 1-bit gray pixels in Aski's measurement. Three other images can differ whichever
copy is made: an enlarged crop (up to 6 of 255 for random RGB pixels), an enlarged premultiplied
image whose bytes come from a provider callback, and a deferred Core Image render, whose result
depends on the regions requested.

Affected releases: Aski measured the defect on macOS 27.2.1. Apple developer forum thread
[851778](https://developer.apple.com/forums/thread/851778) reports it on macOS 26.5.1 and
27.0.1, iOS 26.6.2 and 27.0, and iPadOS 26.7 and 27.0 (FB25211753). No release has been
reported or measured as unaffected, so the lock applies on every release.

## Topics

### Renderers

- ``ASCIIGrid/renderPlainText()``
- ``ASCIIGrid/renderAttributedString()``
- ``ASCIIGrid/renderImage(font:backgroundColor:scale:preserveSourceAspect:)``
- ``ASCIIGrid/renderImage(font:backgroundColor:targetPixelWidth:preserveSourceAspect:)``

### Supporting types

- ``ASCIIFont``
- ``RenderColorSpace``
- ``MaskFallback``
