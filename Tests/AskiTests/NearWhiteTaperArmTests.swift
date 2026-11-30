import CoreGraphics
import Foundation
import Testing

@_spi(AskiResearch) @testable import Aski
@testable import AskiColorLab
import AskiToolSupport

/// ASKI-111 pre-result checks for the near-white ink taper arm, as registered in
/// docs/Research/2026-11-14-aski108-near-white-inspection.md. Expected gains
/// follow from the registered formula by hand; structural checks run on the
/// captured ASKI-108 diagnostic ramp and on flat white and near-white sources.
@Suite(.serialized) struct NearWhiteTaperArmTests {

    // MARK: - Gain arithmetic

    @Test func gainIsZeroHalfAndOneAtTheRegisteredPoints() {
        #expect(NearWhiteTaper.gain(maximumSampleWeight: 0.05) == 0)
        #expect(abs(NearWhiteTaper.gain(maximumSampleWeight: 0.065) - 0.5) < 1e-5)
        #expect(abs(NearWhiteTaper.gain(maximumSampleWeight: 0.08) - 1) < 1e-6)
        #expect(NearWhiteTaper.gain(maximumSampleWeight: 0) == 0)
        #expect(NearWhiteTaper.gain(maximumSampleWeight: 0.04) == 0)
        #expect(NearWhiteTaper.gain(maximumSampleWeight: 0.5) == 1)
        #expect(NearWhiteTaper.gain(maximumSampleWeight: 1) == 1)
    }

    /// Every cell with m >= 0.08 must keep its control state exactly, so the
    /// gain must be exactly 1 there, not merely close to it.
    @Test func gainIsExactlyOneFromTheUpperEdgeAndMonotoneBelowIt() {
        var m: Float = 0.08
        while m <= 1 {
            #expect(NearWhiteTaper.gain(maximumSampleWeight: m) == 1, "m = \(m)")
            m = m.nextUp.nextUp.nextUp.nextUp
            if m > 0.0801 { m += 0.001 }
        }
        var previous: Float = 0
        for step in 0...300 {
            let gain = NearWhiteTaper.gain(maximumSampleWeight: 0.05 + Float(step) * 0.0001)
            #expect(gain >= previous && gain >= 0 && gain <= 1)
            previous = gain
        }
    }

    // MARK: - Hook ties to the shipping query

    /// The maximum covers exactly the footprint's admitted-disc samples. For the
    /// 2x4 cell the disc holds (0,2), (1,1) and (1,3); a black pixel at (0,0) is
    /// outside it and must not raise the maximum.
    @Test func maximumSampleWeightReadsOnlyTheAdmittedDisc() {
        var bytes = [UInt8](repeating: 250, count: 8)
        bytes[0] = 0  // (0,0), outside the disc
        bytes[1 * 2 + 1] = 240  // (1,1), inside
        let context = Self.context(bytes: bytes)
        let kernel = LogPolarKernel(glyphBank: FrozenRenderReference.makeConverter().glyphBank)
        let maximum = kernel.researchQueryMaximumSampleWeight(cell: CellCoord(column: 0, row: 0), in: context)
        #expect(maximum == Self.invertedLuma(240))
        #expect(maximum > NearWhiteTaper.cutoff)
    }

    /// Flat 242 is ink and flat 243 is ground (NearWhiteGroundContractTests);
    /// the maximum must sit on the matching side of the cutoff.
    @Test(arguments: [(UInt8(242), false), (UInt8(243), true), (UInt8(255), true)])
    func maximumSampleWeightAgreesWithTheZeroQuery(gray: UInt8, isGround: Bool) {
        let context = Self.context(bytes: [UInt8](repeating: gray, count: 8))
        let kernel = LogPolarKernel(glyphBank: FrozenRenderReference.makeConverter().glyphBank)
        let cell = CellCoord(column: 0, row: 0)
        let maximum = kernel.researchQueryMaximumSampleWeight(cell: cell, in: context)
        let lanes = kernel.researchQueryShapeVector(cell: cell, in: context)
        #expect(maximum == Self.invertedLuma(gray))
        #expect(lanes.allSatisfy({ $0 == .zero }) == isGround)
        #expect((maximum < NearWhiteTaper.cutoff) == isGround)
    }

    @Test func publicHookMatchesTheControlQueryOnTheCapturedRamp() throws {
        let ramp = try Self.capturedRamp()
        let converter = FrozenRenderReference.makeConverter()
        let queries = try #require(converter.cellQueryDescriptors(ramp, columns: FrozenRenderReference.columns))
        let maxima = try #require(converter.cellQueryMaximumSampleWeights(ramp, columns: FrozenRenderReference.columns))
        #expect(maxima.count == queries.rows * queries.columns)
        var zeroCount = 0
        for row in 0..<queries.rows {
            for column in 0..<queries.columns {
                let zero = queries.lanes(row: row, column: column).allSatisfy { $0 == .zero }
                let m = maxima[row * queries.columns + column]
                if zero { zeroCount += 1 }
                #expect(zero == (m < NearWhiteTaper.cutoff), "cell (\(row),\(column)) m = \(m)")
            }
        }
        #expect(zeroCount > 0 && zeroCount < maxima.count)
        // The reflection does not change the conversion.
        #expect(queries.grid.cells == converter.convert(ramp, columns: FrozenRenderReference.columns).cells)
    }

    // MARK: - Arm checks

    /// A nonzero glyph at half gain must change pixels, so a normalization or
    /// renderer no-op cannot pass.
    @Test func halfGainOnANonzeroGlyphProducesDistinctPixels() throws {
        let arm = try #require(NearWhiteTaper.arm(try Self.capturedRamp()))
        let grid = arm.control
        let index = try #require(
            (0..<(grid.rows * grid.columns)).first { index in
                !arm.zeroQuery[index] && grid.cells[index / grid.columns][index % grid.columns].character != " "
                    && grid.cells[index / grid.columns][index % grid.columns].alpha == 1
            })
        var zeroQuery = [Bool](repeating: true, count: grid.rows * grid.columns)
        zeroQuery[index] = false
        var maxima = [Float](repeating: 0, count: zeroQuery.count)
        maxima[index] = 0.065
        let half = NearWhiteTaper.taper(grid, zeroQuery: zeroQuery, maxima: maxima)
        let cell = half.cells[index / grid.columns][index % grid.columns]
        #expect(abs(cell.alpha - 0.5) < 1e-5)
        #expect(cell.character == grid.cells[index / grid.columns][index % grid.columns].character)
        let control = NearWhiteTaper.render(grid)
        let treated = NearWhiteTaper.render(half)
        #expect(control.width == treated.width && control.height == treated.height)
        #expect(TestImages.deviceRGBBytes(control) != TestImages.deviceRGBBytes(treated))
    }

    @Test func capturedRampChangesItsTransitionBandAndKeepsTheWhiteEndAsGround() throws {
        let ramp = try Self.capturedRamp()
        let arm = try #require(NearWhiteTaper.arm(ramp))
        let invariants = arm.invariants
        #expect(invariants.passes, "\(invariants)")
        #expect(NearWhiteTaper.pixelsEqual(NearWhiteTaper.render(arm.control), FrozenRenderReference.render(ramp)))

        let columns = arm.control.columns
        let row = arm.control.rows / 2
        let firstGround = try #require((0..<columns).first { arm.zeroQuery[row * columns + $0] })
        #expect((firstGround..<columns).allSatisfy { arm.zeroQuery[row * columns + $0] })
        // The band just before ground loses ink on visible glyphs.
        let taperedGlyphs = (0..<firstGround).filter { column in
            let before = arm.control.cells[row][column]
            let after = arm.treatment.cells[row][column]
            return before.character != " " && after.alpha < before.alpha
        }
        #expect(!taperedGlyphs.isEmpty)
        // The white end stays ground: zero-query spaces, unchanged.
        for column in firstGround..<columns {
            #expect(arm.treatment.cells[row][column] == arm.control.cells[row][column])
            #expect(arm.treatment.cells[row][column].character == " ")
        }

        let control = NearWhiteTaper.render(arm.control)
        let treatment = NearWhiteTaper.render(arm.treatment)
        let controlBytes = TestImages.deviceRGBBytes(control)
        let treatmentBytes = TestImages.deviceRGBBytes(treatment)
        #expect(controlBytes != treatmentBytes)
        // Every column that is ground in every row renders as the ground color.
        let groundColumns = (0..<columns).filter { column in
            (0..<arm.control.rows).allSatisfy { arm.zeroQuery[$0 * columns + column] }
        }
        let firstAllGround = try #require(groundColumns.first)
        #expect(groundColumns == Array(firstAllGround..<columns))
        let ground = try Self.groundBytes(width: treatment.width, height: treatment.height, like: treatment)
        let x0 = Int((Double(firstAllGround + 1) * Double(treatment.width) / Double(columns)).rounded(.up))
        try #require(x0 < treatment.width)
        for y in 0..<treatment.height {
            let start = (y * treatment.width + x0) * 4
            let end = (y + 1) * treatment.width * 4
            #expect(Array(treatmentBytes[start..<end]) == Array(ground[start..<end]), "row \(y)")
            if Array(treatmentBytes[start..<end]) != Array(ground[start..<end]) { break }
        }
    }

    @Test(arguments: [UInt8(243), UInt8(250), UInt8(255)])
    func flatWhiteAndNearWhiteRenderAsGround(gray: UInt8) throws {
        let source = try Self.flatImage(gray)
        let arm = try #require(NearWhiteTaper.arm(source))
        let invariants = arm.invariants
        #expect(invariants.passes, "\(invariants)")
        #expect(invariants.taperedCells == 0)
        #expect(arm.zeroQuery.allSatisfy { $0 })
        let rendered = NearWhiteTaper.render(arm.treatment)
        let ground = try Self.groundBytes(width: rendered.width, height: rendered.height, like: rendered)
        #expect(TestImages.deviceRGBBytes(rendered) == ground)
    }

    /// The invariant counter must see each registered violation, so a passing
    /// count is not vacuous.
    @Test func invariantsDetectEachRegisteredViolation() throws {
        let arm = try #require(NearWhiteTaper.arm(try Self.capturedRamp()))
        let grid = arm.control
        let columns = grid.columns
        let zero = try #require(arm.zeroQuery.firstIndex(of: true))
        let full = try #require(
            arm.maxima.indices.first { arm.maxima[$0] >= 0.08 && grid.cells[$0 / columns][$0 % columns].alpha == 1 })

        func mutated(_ index: Int, _ transform: (ASCIICell) -> ASCIICell) -> ASCIIGrid {
            var cells = arm.treatment.cells
            cells[index / columns][index % columns] = transform(cells[index / columns][index % columns])
            return ASCIIGrid(cells: cells, colorSpace: grid.colorSpace, composition: grid.composition)
        }
        func check(_ treatment: ASCIIGrid) -> NearWhiteTaper.Invariants {
            NearWhiteTaper.invariants(control: grid, treatment: treatment, zeroQuery: arm.zeroQuery, maxima: arm.maxima)
        }
        let inked = check(
            mutated(zero) {
                ASCIICell(character: "█", displayColor: $0.displayColor, alpha: $0.alpha, brightness: $0.brightness)
            })
        #expect(inked.zeroQueryCellsChanged == 1 && inked.characterChanges == 1 && !inked.passes)
        let faded = check(
            mutated(full) {
                ASCIICell(
                    character: $0.character, displayColor: $0.displayColor, alpha: $0.alpha * 0.9,
                    brightness: $0.brightness, coverage: $0.coverage)
            })
        #expect(faded.fullGainCellsChanged == 1 && !faded.passes)
        let brighter = check(
            mutated(full) {
                ASCIICell(
                    character: $0.character, displayColor: $0.displayColor, alpha: $0.alpha + 0.5,
                    brightness: $0.brightness, coverage: $0.coverage)
            })
        #expect(brighter.cellsGainingAlpha == 1 && !brighter.passes)
        var maxima = arm.maxima
        maxima[zero] = 0.06
        #expect(
            NearWhiteTaper.invariants(
                control: grid, treatment: arm.treatment, zeroQuery: arm.zeroQuery, maxima: maxima
            ).maximumQueryDisagreements == 1)
    }

    @Test func packetRefusesAKeyInsideThePacketDirectory() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("aski111-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let output = base.appendingPathComponent("packet")
        #expect(throws: NearWhiteTaperPacket.PacketError.self) {
            try NearWhiteTaperPacket.build(
                corpus: base, output: output, key: output.appendingPathComponent("key.json"))
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    // MARK: - Fixtures

    private static func invertedLuma(_ gray: UInt8) -> Float {
        let value = Float(gray) / 255
        return 1 - (0.299 * value + 0.587 * value + 0.114 * value)
    }

    private static func context(bytes gray: [UInt8]) -> ConversionContext {
        let converter = FrozenRenderReference.makeConverter()
        let pixels = gray.flatMap { [$0, $0, $0, UInt8(255)] }
        return ConversionContext(
            pixels: pixels, pixelWidth: 2, pixelHeight: 4,
            cellWidth: 2, cellHeight: 4, columns: 1, rows: 1,
            palette: ResolvedPalette(
                content: converter.palette.content, needsHelmlab: converter.paletteMatching.needsHelmlab),
            options: ResolvedRenderingOptions(converter.options),
            colorSpace: converter.colorSpace,
            colorSampling: converter.colorSampling,
            paletteMatching: converter.paletteMatching,
            gamutMapping: converter.gamutMapping,
            composition: converter.composition
        )
    }

    /// The ASKI-108 diagnostic ramp source as captured.
    private static func capturedRamp() throws -> CGImage {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/Research/Results/2026-11-14-aski108-near-white/diagnostic-ramp-source.png")
        return try DemoImageIO.loadImage(at: url.path)
    }

    private static func flatImage(_ gray: UInt8) throws -> CGImage {
        let width = 152
        let pixels = [UInt8](repeating: 0, count: width * width * 4).enumerated().map { $0.offset % 4 == 3 ? 255 : gray }
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        return try #require(
            CGImage(
                width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// A solid fill of the frozen reference ground in the render's color space.
    private static func groundBytes(width: Int, height: Int, like rendered: CGImage) throws -> [UInt8] {
        let colorSpace = try #require(rendered.colorSpace)
        let ground = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ground.setFillColor(FrozenRenderReference.backgroundColor)
        ground.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return TestImages.deviceRGBBytes(try #require(ground.makeImage()))
    }
}
