import CoreGraphics

/// A 2D grid of matched ASCII cells, the output of `ASCIIConverter.convert(_:columns:)`.
/// Renderers (plain text, attributed string, image) are methods on this type.
public struct ASCIIGrid: Sendable {
    public let cells: [[ASCIICell]]
    /// The number of cells in the widest row.
    public let columns: Int
    public let rows: Int
    public let colorSpace: RenderColorSpace
    public let composition: RenderCompositionPolicy
    public let maskFallback: MaskFallback?
    public let maskGroundColor: CGColor?
    public let maskUsesHardEdges: Bool
    /// Per-cell ground colours from a research per-cell colour fit (ASKI-107),
    /// or `nil`. When set it has exactly the row and column shape of `cells`,
    /// and each entry is in the same encoded colour space as that cell's
    /// `displayColor`; the image renderers and the effects raster fill each
    /// cell with its ground and draw the glyph on top. Kept beside the cells,
    /// not in `ASCIICell`, so grids that never use the fit pay nothing per
    /// cell. Only `ASCIIConverter.convert(_:columns:mask:)` with a per-cell
    /// fit, `ASCIIConverter.convertReportingCellColorFit`, and
    /// `AskiRenderEngine`'s colour-space conversion produce or keep grounds;
    /// every other path that builds a grid from another grid (for example
    /// `applyingOngoingPattern` and the mask character fallback) drops them.
    @_spi(AskiResearch) public let cellGrounds: [[SIMD3<Float>]]?

    public init(
        cells: [[ASCIICell]],
        colorSpace: RenderColorSpace,
        composition: RenderCompositionPolicy = .encodedDisplay8Bit,
        maskFallback: MaskFallback? = nil,
        maskGroundColor: CGColor? = nil,
        maskUsesHardEdges: Bool = false
    ) {
        self.init(
            cells: cells,
            colorSpace: colorSpace,
            composition: composition,
            maskFallback: maskFallback,
            maskGroundColor: maskGroundColor,
            maskUsesHardEdges: maskUsesHardEdges,
            cellGrounds: nil
        )
    }

    /// A grid carrying per-cell grounds (ASKI-107 research SPI). A
    /// `cellGrounds` table whose shape does not match `cells` row for row is
    /// dropped: the grid is built without grounds.
    @_spi(AskiResearch) public init(
        cells: [[ASCIICell]],
        colorSpace: RenderColorSpace,
        composition: RenderCompositionPolicy = .encodedDisplay8Bit,
        maskFallback: MaskFallback? = nil,
        maskGroundColor: CGColor? = nil,
        maskUsesHardEdges: Bool = false,
        cellGrounds: [[SIMD3<Float>]]?
    ) {
        self.cells = cells
        self.rows = cells.count
        self.columns = cells.lazy.map(\.count).max() ?? 0
        self.colorSpace = colorSpace
        self.composition = composition
        self.maskFallback = maskFallback
        self.maskGroundColor = maskGroundColor
        self.maskUsesHardEdges = maskUsesHardEdges
        if let cellGrounds, cellGrounds.count == cells.count,
            zip(cellGrounds, cells).allSatisfy({ $0.count == $1.count })
        {
            self.cellGrounds = cellGrounds
        } else {
            self.cellGrounds = nil
        }
    }
}
