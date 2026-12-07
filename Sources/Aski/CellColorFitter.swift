import CoreGraphics
import CoreText
import simd

/// Applies a `CellColorFit` to a converted grid (ASKI-107): measures each
/// picked glyph's rendered coverage, takes the source structure under it from
/// the sampling lattice, and replaces the cell colours with the solved pair.
internal struct CellColorFitter {
    /// Width in pixels of the cell each glyph's coverage is rasterized in. The
    /// exact-width renderer draws at 4x its output, so at common output widths
    /// a drawn cell is tens of pixels wide; the share of antialiased edge
    /// pixels, which the encoded-composition correction depends on, is
    /// measured at that scale rather than at a 1x terminal size.
    static let coverageCellPixelWidth = 64
    /// The coverage raster draws the font's outlines at this size; the fit
    /// does not depend on the caller's point size.
    static let coveragePointSize: CGFloat = 16

    struct GlyphCoverage {
        let coverage: CellColorFitSolver.Coverage
        /// Mean alpha over each sampling-lattice pixel of the cell, row-major,
        /// top row first.
        let lattice: [Float]
    }

    let fit: CellColorFit
    let colorSpace: RenderColorSpace
    let composition: RenderCompositionPolicy

    func apply(
        rows: [[ASCIICell]],
        context: ConversionContext
    ) -> (rows: [[ASCIICell]], grounds: [[SIMD3<Float>]]?, outcomes: [[CellColorFitOutcome]]) {
        let font = CTFontCreateCopyWithAttributes(fit.font.ctFont, Self.coveragePointSize, nil, nil)
        let pinned = pinnedGround()
        let encoded = composition.kind == .encodedDisplay8Bit
        let lightness: (SIMD3<Float>) -> Float =
            switch colorSpace {
            case .sRGB: { ColorConversion.linearSRGBToOKLAB($0).x }
            case .displayP3: { ColorConversion.linearP3ToOKLAB($0).x }
            }
        var coverages: [Character: GlyphCoverage] = [:]
        var outRows: [[ASCIICell]] = []
        var outcomes: [[CellColorFitOutcome]] = []
        var grounds: [[SIMD3<Float>]] = []
        outRows.reserveCapacity(rows.count)
        outcomes.reserveCapacity(rows.count)
        for (rowIndex, row) in rows.enumerated() {
            var line: [ASCIICell] = []
            var lineOutcomes: [CellColorFitOutcome] = []
            var lineGrounds: [SIMD3<Float>] = []
            line.reserveCapacity(row.count)
            lineOutcomes.reserveCapacity(row.count)
            for (columnIndex, cell) in row.enumerated() {
                let glyph: GlyphCoverage
                if let cached = coverages[cell.character] {
                    glyph = cached
                } else {
                    glyph = Self.glyphCoverage(
                        cell.character, font: font, preserveSourceAspect: fit.preserveSourceAspect,
                        colorSpace: colorSpace, composition: composition,
                        latticeWidth: context.cellWidth, latticeHeight: context.cellHeight)
                    coverages[cell.character] = glyph
                }
                let mean = Self.decoded(cell.displayColor)
                let structure = Self.structure(
                    lattice: glyph.lattice, context: context, column: columnIndex, row: rowIndex)
                let result = CellColorFitSolver.solve(
                    mean: mean, structure: structure, coverage: glyph.coverage, pinnedGround: pinned,
                    encodedComposition: encoded, lightness: lightness)
                line.append(
                    ASCIICell(
                        character: cell.character,
                        displayColor: Self.encoded(result.glyph),
                        alpha: cell.alpha,
                        brightness: cell.brightness,
                        coverage: cell.coverage
                    ))
                if let ground = result.ground { lineGrounds.append(Self.encoded(ground)) }
                lineOutcomes.append(result.outcome)
            }
            outRows.append(line)
            outcomes.append(lineOutcomes)
            grounds.append(lineGrounds)
        }
        // A per-cell fit solves a ground for every cell; a flat fit solves
        // none, so the grid carries no table.
        return (outRows, pinned == nil ? grounds : nil, outcomes)
    }

    /// The flat ground as a linear colour in the grid's gamut, or `nil` for a
    /// per-cell ground. Alpha is ignored; an unconvertible colour is black.
    private func pinnedGround() -> SIMD3<Float>? {
        guard case .flat(let color) = fit.ground else { return nil }
        guard
            let converted = color.converted(to: colorSpace.encodedCGColorSpace, intent: .defaultIntent, options: nil),
            let encoded = ColorConversion.rgbTriple(from: converted.components)
        else {
            return SIMD3(0, 0, 0)
        }
        return Self.decoded(CellColorFitSolver.sanitizedColor(encoded))
    }

    /// Least-squares glyph-minus-ground difference of the source under the
    /// glyph: `Cov(alpha, source) / Var(alpha)` per channel over the cell's
    /// sampling-lattice pixels. Zero when the glyph's alpha does not vary
    /// across those pixels. Fully transparent source pixels are skipped.
    static func structure(lattice: [Float], context: ConversionContext, column: Int, row: Int) -> SIMD3<Float> {
        let width = context.cellWidth
        let height = context.cellHeight
        guard lattice.count == width * height else { return .zero }
        var alphas: [Float] = []
        var colors: [SIMD3<Float>] = []
        alphas.reserveCapacity(lattice.count)
        colors.reserveCapacity(lattice.count)
        context.pixels.withUnsafeBufferPointer { pixels in
            for dy in 0..<height {
                var offset = ((row * height + dy) * context.pixelWidth + column * width) * 4
                for dx in 0..<width {
                    let alphaByte = pixels[offset + 3]
                    if alphaByte > 0 {
                        let alpha = Float(alphaByte) / 255
                        colors.append(
                            SIMD3(
                                ColorConversion.sRGBDecode(min(Float(pixels[offset]) / 255 / alpha, 1)),
                                ColorConversion.sRGBDecode(min(Float(pixels[offset + 1]) / 255 / alpha, 1)),
                                ColorConversion.sRGBDecode(min(Float(pixels[offset + 2]) / 255 / alpha, 1))
                            ))
                        alphas.append(lattice[dy * width + dx])
                    }
                    offset += 4
                }
            }
        }
        guard alphas.count > 1 else { return .zero }
        let count = Float(alphas.count)
        let alphaMean = alphas.reduce(0, +) / count
        let colorMean = colors.reduce(SIMD3<Float>.zero, +) / count
        var variance: Float = 0
        var covariance = SIMD3<Float>.zero
        for (alpha, color) in zip(alphas, colors) {
            let deviation = alpha - alphaMean
            variance += deviation * deviation
            covariance += deviation * (color - colorMean)
        }
        guard variance > 1e-6 * count else { return .zero }
        let result = covariance / variance
        return SIMD3(
            result.x.isFinite ? result.x : 0,
            result.y.isFinite ? result.y : 0,
            result.z.isFinite ? result.z : 0
        )
    }

    /// Rasterizes `character` white on black in one cell of the image
    /// renderer's geometry (advance `0.6 em`, height `advance * 2.2` with
    /// preserved aspect or `1.2 em` without, baseline at the descent), in the
    /// renderer's colour space and glyph-positioning settings. The glyph is
    /// clipped to its cell, as the renderer clips it over a per-cell ground.
    static func glyphCoverage(
        _ character: Character,
        font: CTFont,
        preserveSourceAspect: Bool,
        colorSpace: RenderColorSpace,
        composition: RenderCompositionPolicy,
        latticeWidth: Int,
        latticeHeight: Int
    ) -> GlyphCoverage {
        let blank = GlyphCoverage(
            coverage: CellColorFitSolver.Coverage(alphas: [0], weights: [1]),
            lattice: [Float](repeating: 0, count: max(0, latticeWidth * latticeHeight)))
        let pointSize = CTFontGetSize(font)
        let glyphWidth = pointSize * 0.6
        let glyphHeight =
            preserveSourceAspect
            ? glyphWidth * CGFloat(ASCIITileShape.wide.sourceCellHeightOverWidth)
            : pointSize * 1.2
        let width = coverageCellPixelWidth
        let height = Int((glyphHeight / glyphWidth * CGFloat(width)).rounded())
        guard glyphWidth > 0, glyphWidth.isFinite, height > 0, latticeWidth > 0, latticeHeight > 0,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: composition.cgColorSpace(for: colorSpace),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return blank }

        let white = colorSpace.encodedColor(SIMD3(1, 1, 1), alpha: 1)
        let cell = CGRect(x: 0, y: 0, width: glyphWidth, height: glyphHeight)
        let codepoint = character.unicodeScalars.first?.value ?? 0
        // Antialiased glyph drawing takes the process-wide raster lock
        // (ASKI-112); the pixel reads below run outside it.
        RasterDrawLock.withLock {
            context.setFillColor(colorSpace.encodedColor(SIMD3(0, 0, 0), alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: CGFloat(width) / glyphWidth, y: CGFloat(height) / glyphHeight)
            context.textMatrix = .identity
            context.setAllowsFontSubpixelPositioning(true)
            context.setShouldSubpixelPositionFonts(true)
            context.setAllowsFontSubpixelQuantization(false)
            context.setShouldSubpixelQuantizeFonts(false)
            if (0x2800...0x28FF).contains(codepoint) {
                BrailleRasterizer.draw(codepoint: codepoint, foregroundColor: white, in: context, rect: cell)
            } else {
                var lineCache = CellLineCache(font: ASCIIFont(ctFont: font))
                context.setFillColor(white)
                context.textPosition = CGPoint(x: 0, y: CTFontGetDescent(font))
                CTLineDraw(lineCache.line(for: character), context)
            }
        }
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return blank }

        var histogram = [Float](repeating: 0, count: 256)
        var lattice = [Float](repeating: 0, count: latticeWidth * latticeHeight)
        var latticeCounts = [Float](repeating: 0, count: latticeWidth * latticeHeight)
        for y in 0..<height {
            let latticeY = min(latticeHeight - 1, y * latticeHeight / height)
            for x in 0..<width {
                let value = data[(y * width + x) * 4]
                histogram[Int(value)] += 1
                let index = latticeY * latticeWidth + min(latticeWidth - 1, x * latticeWidth / width)
                lattice[index] += Float(value) / 255
                latticeCounts[index] += 1
            }
        }
        for index in lattice.indices where latticeCounts[index] > 0 {
            lattice[index] /= latticeCounts[index]
        }
        var alphas: [Float] = []
        var weights: [Float] = []
        for (value, count) in histogram.enumerated() where count > 0 {
            alphas.append(Float(value) / 255)
            weights.append(count)
        }
        return GlyphCoverage(coverage: CellColorFitSolver.Coverage(alphas: alphas, weights: weights), lattice: lattice)
    }

    static func decoded(_ encoded: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            ColorConversion.sRGBDecode(encoded.x),
            ColorConversion.sRGBDecode(encoded.y),
            ColorConversion.sRGBDecode(encoded.z)
        )
    }

    static func encoded(_ linear: SIMD3<Float>) -> SIMD3<Float> {
        let clamped = CellColorFitSolver.sanitizedColor(linear)
        return SIMD3(
            ColorConversion.sRGBEncode(clamped.x),
            ColorConversion.sRGBEncode(clamped.y),
            ColorConversion.sRGBEncode(clamped.z)
        )
    }
}
