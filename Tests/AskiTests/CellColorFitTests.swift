import CoreGraphics
import Foundation
import Testing
import simd

@_spi(AskiResearch) @testable import Aski

/// ASKI-107: the per-cell two-colour fit. Solver arithmetic on synthetic
/// coverage, the converter post-pass on synthetic images, and the renderer's
/// per-cell grounds. No corpus image is used here.
@Suite struct CellColorFitTests {
    typealias Solver = CellColorFitSolver

    static func lightness(_ rgb: SIMD3<Float>) -> Float { ColorConversion.linearSRGBToOKLAB(rgb).x }

    /// A glyph covering `ink` of the cell fully and the rest not at all.
    static func hardCoverage(_ ink: Float) -> Solver.Coverage {
        Solver.Coverage(alphas: [0, 1], weights: [1 - ink, ink])
    }

    /// An antialiased glyph: some pixels at partial alpha.
    static let softCoverage = Solver.Coverage(alphas: [0, 0.25, 0.5, 0.75, 1], weights: [60, 6, 6, 6, 22])

    static func solve(
        _ mean: SIMD3<Float>,
        structure: SIMD3<Float> = .zero,
        coverage: Solver.Coverage = hardCoverage(0.2),
        ground: SIMD3<Float>? = nil,
        encoded: Bool = false
    ) -> Solver.Result {
        Solver.solve(
            mean: mean, structure: structure, coverage: coverage, pinnedGround: ground,
            encodedComposition: encoded, lightness: lightness)
    }

    static func realized(_ result: Solver.Result, coverage: Solver.Coverage, ground: SIMD3<Float>? = nil, encoded: Bool)
        -> SIMD3<Float>
    {
        let b = result.ground ?? ground ?? .zero
        return SIMD3(
            Solver.realizedMean(glyph: result.glyph.x, ground: b.x, coverage: coverage, encoded: encoded),
            Solver.realizedMean(glyph: result.glyph.y, ground: b.y, coverage: coverage, encoded: encoded),
            Solver.realizedMean(glyph: result.glyph.z, ground: b.z, coverage: coverage, encoded: encoded)
        )
    }

    static func inGamut(_ color: SIMD3<Float>) -> Bool {
        (0..<3).allSatisfy { color[$0].isFinite && color[$0] >= 0 && color[$0] <= 1 }
    }

    // MARK: Solver

    @Test func structureFromTheSourceIsKeptAndTheMeanIsExact() throws {
        let coverage = Self.hardCoverage(0.25)
        let mean = SIMD3<Float>(0.4, 0.3, 0.2)
        // Source: glyph pixels brighter than the rest by 0.4 on every channel.
        let result = Self.solve(mean, structure: SIMD3(0.4, 0.4, 0.4), coverage: coverage)
        #expect(result.outcome == .exact)
        let ground = try #require(result.ground)
        // F = m + (1 - k) d, B = m - k d.
        #expect(abs(result.glyph.x - 0.7) < 1e-5)
        #expect(abs(ground.x - 0.3) < 1e-5)
        #expect(simd_length(Self.realized(result, coverage: coverage, encoded: false) - mean) < 1e-5)
        #expect(Self.lightness(result.glyph) - Self.lightness(ground) >= Solver.contrastFloor)
    }

    @Test func flatCellMeetsTheFloorWithTheMeanExact() throws {
        let coverage = Self.hardCoverage(0.2)
        let mean = SIMD3<Float>(0.18, 0.18, 0.18)
        let result = Self.solve(mean, coverage: coverage)
        #expect(result.outcome == .floorBinding)
        let ground = try #require(result.ground)
        let separation = Self.lightness(result.glyph) - Self.lightness(ground)
        #expect(separation >= Solver.contrastFloor)
        // Bisection stops at the floor rather than overshooting far past it.
        #expect(separation < Solver.contrastFloor + 1e-3)
        #expect(simd_length(Self.realized(result, coverage: coverage, encoded: false) - mean) < 1e-5)
    }

    @Test func floorWinsInHighlightsAndTheMeanDrifts() throws {
        let coverage = Self.hardCoverage(0.2)
        let white = SIMD3<Float>(1, 1, 1)
        let result = Self.solve(white, coverage: coverage)
        #expect(result.outcome == .drifted)
        let ground = try #require(result.ground)
        #expect(result.glyph == white)
        #expect(Self.lightness(result.glyph) - Self.lightness(ground) >= Solver.contrastFloor - 1e-5)
        #expect(Self.inGamut(ground))
    }

    @Test func floorWinsInBlackAndTheMeanDrifts() throws {
        let result = Self.solve(.zero)
        #expect(result.outcome == .drifted)
        let ground = try #require(result.ground)
        #expect(Self.lightness(result.glyph) - Self.lightness(ground) >= Solver.contrastFloor - 1e-5)
        #expect(ground == .zero)
    }

    @Test func strongSourceEdgeClipsAtTheGamutEdgeWithTheMeanExact() throws {
        // The source edge asks for a glyph red of 2.0; it clips to 1 and the
        // ground absorbs the rest of the cell average.
        let coverage = Self.hardCoverage(0.3)
        let mean = SIMD3<Float>(0.6, 0.1, 0.1)
        let result = Self.solve(mean, structure: SIMD3(2, 0, 0), coverage: coverage)
        #expect(result.outcome == .exact)
        let ground = try #require(result.ground)
        #expect(result.glyph.x == 1)
        #expect(abs(ground.x - 0.3 / 0.7) < 1e-5)
        #expect(simd_length(Self.realized(result, coverage: coverage, encoded: false) - mean) < 1e-5)
    }

    @Test func saturatedHighlightClipsAndDriftsToMeetTheFloor() throws {
        // Bright pure red: no in-gamut pair keeps both the mean and the floor.
        let result = Self.solve(SIMD3(0.9, 0, 0), structure: SIMD3(2, 0, 0), coverage: Self.hardCoverage(0.3))
        #expect(result.outcome == .drifted)
        let ground = try #require(result.ground)
        #expect(Self.inGamut(result.glyph))
        #expect(Self.inGamut(ground))
        #expect(Self.lightness(result.glyph) - Self.lightness(ground) >= Solver.contrastFloor - 1e-5)
    }

    @Test func pinnedGroundFitsTheGlyphOnly() {
        let coverage = Self.hardCoverage(0.5)
        let black = SIMD3<Float>(0, 0, 0)
        let result = Self.solve(SIMD3(0.1, 0.1, 0.1), coverage: coverage, ground: black)
        #expect(result.ground == nil)
        #expect(result.outcome == .exact)
        #expect(abs(result.glyph.x - 0.2) < 1e-6)
        #expect(
            simd_length(Self.realized(result, coverage: coverage, ground: black, encoded: false) - SIMD3(0.1, 0.1, 0.1))
                < 1e-6)
    }

    @Test func pinnedGroundThatCannotReachTheMeanDrifts() {
        // A light cell on black with 20% ink cannot average to 0.9.
        let result = Self.solve(SIMD3(0.9, 0.9, 0.9), coverage: Self.hardCoverage(0.2), ground: .zero)
        #expect(result.outcome == .drifted)
        #expect(result.glyph == SIMD3(1, 1, 1))
    }

    @Test func pinnedWhiteGroundCannotMeetTheFloor() {
        let result = Self.solve(SIMD3(0.5, 0.5, 0.5), ground: SIMD3(1, 1, 1))
        #expect(result.outcome == .floorUnmet)
        #expect(result.ground == nil)
        #expect(Self.inGamut(result.glyph))
    }

    @Test func pinnedGroundBelowTheFloorBrightensTheGlyph() {
        // A dark cell on black: the exact glyph is too dark to clear the floor.
        let result = Self.solve(SIMD3(0.0002, 0.0002, 0.0002), coverage: Self.hardCoverage(0.5), ground: .zero)
        #expect(result.outcome == .drifted)
        #expect(Self.lightness(result.glyph) >= Solver.contrastFloor)
    }

    @Test func blankGlyphKeepsTheCellColourAsGround() {
        let mean = SIMD3<Float>(0.3, 0.5, 0.7)
        let blank = Solver.Coverage(alphas: [0], weights: [1])
        let perCell = Self.solve(mean, coverage: blank)
        #expect(perCell == Solver.Result(glyph: mean, ground: mean, outcome: .blank))
        let flat = Self.solve(mean, coverage: blank, ground: .zero)
        #expect(flat == Solver.Result(glyph: mean, ground: nil, outcome: .blank))
    }

    @Test func fullCoverageKeepsTheMeanAndDarkensTheHiddenGround() throws {
        let full = Solver.Coverage(alphas: [1], weights: [1])
        let mean = SIMD3<Float>(0.5, 0.4, 0.3)
        let result = Self.solve(mean, coverage: full)
        #expect(result.outcome == .exact)
        #expect(result.glyph == mean)
        let ground = try #require(result.ground)
        #expect(Self.lightness(mean) - Self.lightness(ground) >= Solver.contrastFloor - 1e-5)
    }

    @Test func zeroVarianceStructureFallsBackToTheMean() throws {
        // No source structure: the solve starts from F = B = m and only the
        // floor separates them.
        let result = Self.solve(SIMD3(0.5, 0.5, 0.5), structure: .zero, coverage: Self.hardCoverage(0.3))
        #expect(result.outcome == .floorBinding)
        let ground = try #require(result.ground)
        #expect(result.glyph.x > 0.5)
        #expect(ground.x < 0.5)
    }

    @Test func nonFiniteInputsDoNotTrap() {
        let nan = Float.nan
        let inf = Float.infinity
        let results = [
            Self.solve(SIMD3(nan, 0.5, inf), structure: SIMD3(inf, -inf, nan)),
            Self.solve(SIMD3(2, -1, 0.5), structure: SIMD3(100, -100, 0)),
            Self.solve(SIMD3(0.5, 0.5, 0.5), coverage: Solver.Coverage(alphas: [nan, 0.5], weights: [1, nan])),
            Self.solve(SIMD3(0.5, 0.5, 0.5), coverage: Solver.Coverage(alphas: [], weights: [])),
            Self.solve(SIMD3(nan, nan, nan), ground: SIMD3(nan, inf, -inf)),
        ]
        for result in results {
            #expect(Self.inGamut(result.glyph))
            #expect(result.ground.map(Self.inGamut) ?? true)
        }
    }

    @Test func encodedCompositionCorrectionKeepsTheRealizedMean() throws {
        let coverage = Self.softCoverage
        for mean in [SIMD3<Float>(0.3, 0.2, 0.1), SIMD3(0.05, 0.4, 0.6), SIMD3(0.18, 0.18, 0.18)] {
            let result = Self.solve(mean, structure: SIMD3(0.2, 0.1, 0.05), coverage: coverage, encoded: true)
            #expect(result.outcome == .exact || result.outcome == .floorBinding)
            let realized = Self.realized(result, coverage: coverage, encoded: true)
            for channel in 0..<3 {
                #expect(abs(realized[channel] - mean[channel]) <= Solver.driftTolerance)
            }
            let ground = try #require(result.ground)
            #expect(Self.lightness(result.glyph) - Self.lightness(ground) >= Solver.contrastFloor)
        }
    }

    @Test func encodedMixIsDarkerThanTheLinearModelAtPartialAlpha() {
        // Why the correction exists: at alpha 0.5 the encoded mix of black and
        // white is 0.214 in linear light, not 0.5.
        let half = Solver.Coverage(alphas: [0.5], weights: [1])
        #expect(abs(Solver.realizedMean(glyph: 1, ground: 0, coverage: half, encoded: true) - 0.214) < 1e-3)
        #expect(abs(Solver.realizedMean(glyph: 1, ground: 0, coverage: half, encoded: false) - 0.5) < 1e-6)
    }

    // MARK: Converter and renderer

    static func image(width: Int, height: Int, pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                let offset = (y * width + x) * 4
                bytes[offset] = r
                bytes[offset + 1] = g
                bytes[offset + 2] = b
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    static func ramp() throws -> CGImage {
        try image(width: 240, height: 160) { x, y in
            (UInt8(x * 255 / 239), UInt8(y * 255 / 159), UInt8((x + y) % 256))
        }
    }

    @Test func defaultConverterLeavesCellsWithoutGround() throws {
        let image = try Self.ramp()
        let converter = DefaultConverter()
        #expect(converter.cellColorFit == nil)
        let grid = converter.convert(image, columns: 24)
        #expect(!grid.cells.isEmpty)
        #expect(grid.cellGrounds == nil)
    }

    /// Research storage must not grow the cell: per-cell grounds live in
    /// `ASCIIGrid.cellGrounds`, so every grid's cells keep main's 48-byte
    /// stride whether or not a fit is used.
    @Test func cellStaysFortyEightBytes() {
        #expect(MemoryLayout<ASCIICell>.stride == 48)
    }

    @Test func groundTableOfTheWrongShapeIsDroppedWithoutTrapping() {
        let cell = ASCIICell(character: "o", displayColor: SIMD3(1, 1, 1), alpha: 1, brightness: 0.5)
        let cells = [[cell, cell], [cell, cell]]
        let ground = SIMD3<Float>(0.2, 0.2, 0.2)
        #expect(ASCIIGrid(cells: cells, colorSpace: .sRGB).cellGrounds == nil)
        #expect(ASCIIGrid(cells: cells, colorSpace: .sRGB, cellGrounds: [[ground, ground], [ground, ground]]).cellGrounds != nil)
        #expect(ASCIIGrid(cells: cells, colorSpace: .sRGB, cellGrounds: [[ground, ground]]).cellGrounds == nil)
        #expect(ASCIIGrid(cells: cells, colorSpace: .sRGB, cellGrounds: [[ground, ground], [ground]]).cellGrounds == nil)
        #expect(ASCIIGrid(cells: cells, colorSpace: .sRGB, cellGrounds: [[ground, ground], [ground, ground, ground]]).cellGrounds == nil)
        let ragged = [[cell, cell], [cell]]
        #expect(ASCIIGrid(cells: ragged, colorSpace: .sRGB, cellGrounds: [[ground, ground], [ground]]).cellGrounds != nil)
    }

    @Test func fitKeepsCharactersAndSetsGroundsOnARamp() throws {
        let image = try Self.ramp()
        var converter = DefaultConverter()
        let plain = converter.convert(image, columns: 24)
        converter.cellColorFit = CellColorFit(font: .system(size: 10), preserveSourceAspect: true)
        let (fitted, outcomes) = converter.convertReportingCellColorFit(
            image, columns: 24, fit: try #require(converter.cellColorFit))
        #expect(fitted.cells == converter.convert(image, columns: 24).cells)
        #expect(fitted.columns == plain.columns && fitted.rows == plain.rows)
        #expect(outcomes.count == fitted.rows)
        let grounds = try #require(fitted.cellGrounds)
        #expect(converter.convert(image, columns: 24).cellGrounds == grounds)
        #expect(grounds.map(\.count) == fitted.cells.map(\.count))
        for (fittedRow, plainRow) in zip(fitted.cells, plain.cells) {
            for (cell, original) in zip(fittedRow, plainRow) {
                #expect(cell.character == original.character)
                #expect(cell.alpha == original.alpha)
                #expect(cell.brightness == original.brightness)
                #expect(Self.inGamut(cell.displayColor))
            }
        }
        #expect(grounds.allSatisfy { $0.allSatisfy(Self.inGamut) })
        // Every non-blank cell meets the floor on the colours the grid stores.
        for (rowIndex, (row, rowOutcomes)) in zip(fitted.cells, outcomes).enumerated() {
            for (columnIndex, (cell, outcome)) in zip(row, rowOutcomes).enumerated() where outcome != .blank {
                let glyph = CellColorFitter.decoded(cell.displayColor)
                let ground = CellColorFitter.decoded(grounds[rowIndex][columnIndex])
                #expect(Self.lightness(glyph) - Self.lightness(ground) >= Solver.contrastFloor - 1e-6)
            }
        }
    }

    @Test func flatFieldFitIsUniformAndKeepsTheColour() throws {
        let image = try Self.image(width: 120, height: 80) { _, _ in (180, 120, 60) }
        var converter = DefaultConverter()
        converter.cellColorFit = CellColorFit(font: .system(size: 10), preserveSourceAspect: true)
        let grid = converter.convert(image, columns: 12)
        let first = try #require(grid.cells.first?.first)
        let grounds = try #require(grid.cellGrounds)
        for (rowIndex, row) in grid.cells.enumerated() {
            for (columnIndex, cell) in row.enumerated() where cell.character == first.character {
                #expect(cell.displayColor == first.displayColor)
                #expect(grounds[rowIndex][columnIndex] == grounds[0][0])
            }
        }
    }

    @Test func flatModeLeavesGroundNil() throws {
        let image = try Self.ramp()
        var converter = DefaultConverter()
        converter.cellColorFit = CellColorFit(
            ground: .flat(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)), font: .system(size: 10))
        let grid = converter.convert(image, columns: 16)
        #expect(!grid.cells.isEmpty)
        #expect(grid.cellGrounds == nil)
    }

    @Test func extendedRangeRenderRejectsGroundedGrids() throws {
        let image = try Self.ramp()
        var converter = DefaultConverter()
        converter.cellColorFit = CellColorFit(font: .system(size: 10))
        let grid = converter.convert(image, columns: 8)
        #expect(grid.cellGrounds != nil)
        let hdr = grid.renderExtendedRangeImage(
            font: .system(size: 10), backgroundColor: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), scale: 1,
            emission: EmissionOptions(k: 2, threshold: 0.4, maxHeadroom: 4))
        #expect(hdr == nil)
    }

    /// Renders a uniform grid of `character` with the given glyph and ground
    /// (encoded sRGB) at the decisive geometry: 132 columns at 1760 px with
    /// preserved aspect.
    static func renderUniform(
        _ character: Character, glyph: SIMD3<Float>, ground: SIMD3<Float>, rows: Int = 3
    ) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let cell = ASCIICell(character: character, displayColor: glyph, alpha: 1, brightness: 0.5)
        let grid = ASCIIGrid(
            cells: Array(repeating: Array(repeating: cell, count: 132), count: rows), colorSpace: .sRGB,
            cellGrounds: Array(repeating: Array(repeating: ground, count: 132), count: rows))
        let image = grid.renderImage(
            font: .system(size: 10), backgroundColor: CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1),
            targetPixelWidth: 1760, preserveSourceAspect: true)
        let context = try #require(
            CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        return (Array(UnsafeBufferPointer(start: data, count: image.width * image.height * 4)), image.width, image.height)
    }

    /// Whole pixel rows the grid covers, counted from the bottom of the
    /// render: rows × the 1760/132 cell width × 2.2.
    static func gridPixelRows(_ render: (bytes: [UInt8], width: Int, height: Int), rows: Int = 3) -> Int {
        Int((Double(rows) * Double(render.width) / 132 * 2.2).rounded(.down))
    }

    @Test func groundsTileTheCanvasWithNoBackgroundShowing() throws {
        // Magenta background, grey ground, white glyph: no magenta pixel may
        // remain once every cell has a ground.
        // The canvas height is rounded up, so the background may show in the
        // partial pixel row above the grid; every row the grid covers is ground.
        let render = try Self.renderUniform("o", glyph: SIMD3(1, 1, 1), ground: SIMD3(0.5, 0.5, 0.5))
        let firstGridRow = render.height - Self.gridPixelRows(render)
        #expect(firstGridRow >= 0 && firstGridRow <= 1)
        var magentaRows = Set<Int>()
        for index in stride(from: 0, to: render.bytes.count, by: 4)
        where render.bytes[index] > 200 && render.bytes[index + 1] < 50 && render.bytes[index + 2] > 200 {
            magentaRows.insert(index / 4 / render.width)
        }
        #expect(magentaRows.allSatisfy { $0 < firstGridRow }, "background rows: \(magentaRows.sorted())")
    }

    /// Ruling item 3 evidence: a glyph/ground pair exactly at the floor
    /// (ΔL = 0.10 on the stored colours) reads below 0.10 when measured from
    /// rendered pixels, because the pixels classed as glyph (mask above 0.5)
    /// include antialiased edges mixed with the ground at 13 px cells.
    @Test func pixelMeasuredContrastIsDilutedByAntialiasing() throws {
        // Achromatic OKLab L is the cube root of linear luminance.
        let groundLinear: Float = 0.125  // L = 0.5
        let glyphLinear: Float = 0.216  // L = 0.6
        let ground = SIMD3<Float>(repeating: ColorConversion.sRGBEncode(groundLinear))
        let glyph = SIMD3<Float>(repeating: ColorConversion.sRGBEncode(glyphLinear))
        #expect(abs(Self.lightness(SIMD3(repeating: glyphLinear)) - Self.lightness(SIMD3(repeating: groundLinear)) - 0.1) < 1e-4)

        var diluted: [Float] = []
        for character in ["o", "#", "@", "."] as [Character] {
            let colour = try Self.renderUniform(character, glyph: glyph, ground: ground)
            let mask = try Self.renderUniform(character, glyph: SIMD3(1, 1, 1), ground: SIMD3(0, 0, 0))
            var glyphSum: Float = 0
            var glyphCount: Float = 0
            var groundSum: Float = 0
            var groundCount: Float = 0
            let firstGridRow = colour.height - Self.gridPixelRows(colour)
            for index in stride(from: firstGridRow * colour.width * 4, to: colour.bytes.count, by: 4) {
                let maskValue = Float(mask.bytes[index]) / 255
                let value = ColorConversion.sRGBDecode(Float(colour.bytes[index]) / 255)
                if maskValue > 0.5 {
                    glyphSum += value
                    glyphCount += 1
                } else if maskValue < 0.1 {
                    groundSum += value
                    groundCount += 1
                }
            }
            #expect(glyphCount > 0 && groundCount > 0)
            let measured =
                Self.lightness(SIMD3(repeating: glyphSum / glyphCount))
                - Self.lightness(SIMD3(repeating: groundSum / groundCount))
            diluted.append(measured)
            print("ASKI-107 dilution: glyph \(character) pixel-measured ΔL \(measured)")
        }
        #expect(diluted.allSatisfy { $0 < 0.1 && $0 > 0 })
    }
}
