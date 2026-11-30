import CoreGraphics
import Foundation

@_spi(AskiResearch) import Aski
import AskiToolSupport

/// The ASKI-111 lab arm, exactly as pre-registered in
/// `docs/Research/2026-11-14-aski108-near-white-inspection.md`, section
/// "Pre-registered future lab arm: taper existing ink toward ground".
///
/// The control is `FrozenRenderReference`. The arm leaves the descriptor and the
/// selected glyph unchanged and varies only the existing cell ink alpha after
/// matching. A cell whose control query is all-zero keeps its control cell
/// exactly. Every other cell has its alpha multiplied by
/// `gain = t*t*(3 - 2*t)`, `t = clamp((m - 0.05) / 0.03, 0, 1)`, where `m` is
/// the maximum pre-rejection query sample weight over the cell's footprint
/// (`ASCIIConverter.cellQueryMaximumSampleWeights`). No other parameter exists.
enum NearWhiteTaper {
    /// The shipping admitted-weight cutoff, where the gain is zero.
    static let cutoff: Float = 0.05
    /// The registered taper width; the gain reaches one at `cutoff + width`.
    static let width: Float = 0.03

    static func gain(maximumSampleWeight m: Float) -> Float {
        let t = min(max((m - cutoff) / width, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The arm applied to a control grid. `zeroQuery` and `maxima` are
    /// row-major over the grid's cells.
    static func taper(_ grid: ASCIIGrid, zeroQuery: [Bool], maxima: [Float]) -> ASCIIGrid {
        precondition(zeroQuery.count == grid.rows * grid.columns && maxima.count == zeroQuery.count)
        let cells = grid.cells.enumerated().map { row, cells in
            cells.enumerated().map { column, cell in
                let index = row * grid.columns + column
                if zeroQuery[index] { return cell }
                return ASCIICell(
                    character: cell.character, displayColor: cell.displayColor,
                    alpha: cell.alpha * gain(maximumSampleWeight: maxima[index]),
                    brightness: cell.brightness, coverage: cell.coverage)
            }
        }
        return ASCIIGrid(
            cells: cells, colorSpace: grid.colorSpace, composition: grid.composition,
            maskFallback: grid.maskFallback, maskGroundColor: grid.maskGroundColor,
            maskUsesHardEdges: grid.maskUsesHardEdges)
    }

    /// The registered structural checks, counted over one control/treatment pair.
    /// Every count except `taperedCells` must be zero for the arm to stand.
    struct Invariants: Equatable, CustomStringConvertible {
        var cells = 0
        /// Control zero-query cells whose treatment cell differs from control.
        var zeroQueryCellsChanged = 0
        /// Control zero-query cells that are not spaces.
        var zeroQueryCellsWithGlyph = 0
        /// Cells whose treatment alpha exceeds the control alpha.
        var cellsGainingAlpha = 0
        /// Cells with `m >= cutoff + width` whose treatment cell differs from control.
        var fullGainCellsChanged = 0
        /// Cells whose character differs between control and treatment.
        var characterChanges = 0
        /// Zero-query cells with `m >= cutoff`, or nonzero-query cells with
        /// `m < cutoff`: the maximum disagrees with the shipping query.
        var maximumQueryDisagreements = 0
        /// Cells whose alpha the treatment reduced. Reported, not a violation.
        var taperedCells = 0

        var passes: Bool {
            zeroQueryCellsChanged == 0 && zeroQueryCellsWithGlyph == 0 && cellsGainingAlpha == 0
                && fullGainCellsChanged == 0 && characterChanges == 0 && maximumQueryDisagreements == 0
        }

        var description: String {
            [
                "cells: \(cells)",
                "zeroQueryCellsChanged: \(zeroQueryCellsChanged)",
                "zeroQueryCellsWithGlyph: \(zeroQueryCellsWithGlyph)",
                "cellsGainingAlpha: \(cellsGainingAlpha)",
                "fullGainCellsChanged: \(fullGainCellsChanged)",
                "characterChanges: \(characterChanges)",
                "maximumQueryDisagreements: \(maximumQueryDisagreements)",
                "taperedCells: \(taperedCells)",
                "invariantsPass: \(passes)",
            ].joined(separator: "\n")
        }
    }

    static func invariants(
        control: ASCIIGrid, treatment: ASCIIGrid, zeroQuery: [Bool], maxima: [Float]
    ) -> Invariants {
        var result = Invariants()
        for row in 0..<control.rows {
            for column in 0..<control.columns {
                let index = row * control.columns + column
                let before = control.cells[row][column]
                let after = treatment.cells[row][column]
                result.cells += 1
                if zeroQuery[index] {
                    if after != before { result.zeroQueryCellsChanged += 1 }
                    if before.character != " " { result.zeroQueryCellsWithGlyph += 1 }
                }
                if after.alpha > before.alpha { result.cellsGainingAlpha += 1 }
                if after.alpha < before.alpha { result.taperedCells += 1 }
                if maxima[index] >= cutoff + width, after != before { result.fullGainCellsChanged += 1 }
                if after.character != before.character { result.characterChanges += 1 }
                if zeroQuery[index] == (maxima[index] >= cutoff) { result.maximumQueryDisagreements += 1 }
            }
        }
        return result
    }

    struct Arm {
        let control: ASCIIGrid
        let treatment: ASCIIGrid
        let zeroQuery: [Bool]
        let maxima: [Float]
        let geometry: SamplingGeometry
        var invariants: Invariants {
            NearWhiteTaper.invariants(
                control: control, treatment: treatment, zeroQuery: zeroQuery, maxima: maxima)
        }
    }

    /// The control grid, its query state, and the treatment, all from the
    /// frozen reference's own conversion of `image`.
    static func arm(_ image: CGImage) -> Arm? {
        let converter = FrozenRenderReference.makeConverter()
        let columns = FrozenRenderReference.columns
        guard let queries = converter.cellQueryDescriptors(image, columns: columns),
            let maxima = converter.cellQueryMaximumSampleWeights(image, columns: columns),
            let geometry = converter.samplingGeometry(image, columns: columns),
            queries.grid.rows == queries.rows, queries.grid.columns == queries.columns,
            geometry.rows == queries.rows, geometry.columns == queries.columns,
            maxima.count == queries.rows * queries.columns
        else { return nil }
        let zeroQuery = (0..<maxima.count).map { index in
            queries.lanes(row: index / queries.columns, column: index % queries.columns)
                .allSatisfy { $0 == .zero }
        }
        return Arm(
            control: queries.grid,
            treatment: taper(queries.grid, zeroQuery: zeroQuery, maxima: maxima),
            zeroQuery: zeroQuery, maxima: maxima, geometry: geometry)
    }

    /// Renders a grid with the frozen reference's unchanged render settings.
    static func render(_ grid: ASCIIGrid) -> CGImage {
        grid.renderImage(
            font: FrozenRenderReference.font, backgroundColor: FrozenRenderReference.backgroundColor,
            scale: FrozenRenderReference.scale, preserveSourceAspect: true)
    }

    static func pixelsEqual(_ left: CGImage, _ right: CGImage) -> Bool {
        guard left.width == right.width, left.height == right.height,
            left.bytesPerRow == right.bytesPerRow, left.bitmapInfo == right.bitmapInfo,
            let leftData = left.dataProvider?.data, let rightData = right.dataProvider?.data
        else { return false }
        return (leftData as Data) == (rightData as Data)
    }
}
