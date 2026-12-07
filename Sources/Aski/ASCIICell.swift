import simd

public struct ASCIICell: Sendable, Hashable {
    /// The selected character for this cell.
    public let character: Character

    /// Display-ready color in the grid's `RenderColorSpace`, already palette-matched
    /// and gamut-mapped. Channels are 0...1 (r, g, b).
    public let displayColor: SIMD3<Float>

    /// The cell's ground colour, in the same space as `displayColor`, or `nil`
    /// when the cell is drawn on the renderer's background. Research SPI
    /// (ASKI-107): only an `ASCIIConverter.cellColorFit` with a per-cell ground
    /// sets it; the image renderers then fill the cell with it and draw the
    /// glyph in `displayColor` on top. Declared next to `displayColor` so the
    /// cell stays 64 bytes.
    @_spi(AskiResearch) public let groundColor: SIMD3<Float>?

    /// Source alpha, preserved through the pipeline. 0...1.
    /// Renderers composite against the caller-supplied background at render time.
    public let alpha: Float

    /// Adjusted source OKLAB L — the cell's averaged source-pixel L after
    /// `RenderingOptions.brightness` and `.contrast` adjustments. This is the L
    /// used for brightness-based matching (logPolar top-K, dotMatrix nearest-
    /// brightness pick) and palette lookup. 0...1.
    ///
    /// - Note: Describes the *source* (post-adjustment), not the L embedded in
    ///   `displayColor`. With a non-trivial palette these diverge — e.g., with
    ///   `BuiltInPalette.monochrome`, every `displayColor` is white, but
    ///   `brightness` still tracks the source pixel luminance.
    ///
    /// - Note: At default `RenderingOptions` (brightness=0, contrast=0) this
    ///   equals the pre-A1 raw source L bit-identically.
    public let brightness: Float

    /// Per-cell mask coverage. White mask pixels produce `1`; black mask pixels
    /// produce `0`. Renderers multiply this into cell alpha.
    public let coverage: Float

    public init(
        character: Character,
        displayColor: SIMD3<Float>,
        alpha: Float,
        brightness: Float,
        coverage: Float = 1.0
    ) {
        self.init(
            character: character, displayColor: displayColor, alpha: alpha, brightness: brightness,
            coverage: coverage, groundColor: nil)
    }

    /// A cell with a per-cell ground colour (ASKI-107 research SPI).
    @_spi(AskiResearch) public init(
        character: Character,
        displayColor: SIMD3<Float>,
        alpha: Float,
        brightness: Float,
        coverage: Float,
        groundColor: SIMD3<Float>?
    ) {
        self.character = character
        self.displayColor = displayColor
        self.alpha = alpha
        self.brightness = brightness
        self.coverage = coverage
        self.groundColor = groundColor
    }
}
