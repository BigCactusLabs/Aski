import CoreGraphics
import Foundation

// MARK: - ASKI-107 AC#1 full-colour fidelity instrument

/// Measures how well a rendered PNG keeps its source's tone and colour, cell by
/// cell, in linear light. Everything here is lab-local arithmetic so the
/// instrument does not share code with the renderer it measures; the protocol
/// and metric definitions are in
/// docs/Research/2026-11-30-aski107-fullcolor-tone-baseline.md.
public enum FullColorFidelity {

    // MARK: Colour arithmetic

    /// sRGB transfer decode of an encoded component in 0...1.
    public static func srgbDecode(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    /// sRGB transfer encode of a linear component, clamped to 0...1.
    public static func srgbEncode(_ value: Double) -> Double {
        let clamped = min(max(value, 0), 1)
        return clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1 / 2.4) - 0.055
    }

    /// Relative luminance of linear sRGB (Rec. 709 primaries).
    public static func luminance(_ rgb: SIMD3<Double>) -> Double {
        0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
    }

    /// OKLab (Ottosson 2020) of linear sRGB.
    public static func oklab(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        let l = 0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z
        let m = 0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z
        let s = 0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z
        let lc = cbrt(l)
        let mc = cbrt(m)
        let sc = cbrt(s)
        return SIMD3(
            0.2104542553 * lc + 0.7936177850 * mc - 0.0040720468 * sc,
            1.9779984951 * lc - 2.4285922050 * mc + 0.4505937099 * sc,
            0.0259040371 * lc + 0.7827717662 * mc - 0.8086757660 * sc
        )
    }

    /// Euclidean OKLab difference of two linear sRGB colours.
    public static func deltaEOK(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>) -> Double {
        let d = oklab(lhs) - oklab(rhs)
        return (d * d).sum().squareRoot()
    }

    /// WCAG 2 contrast ratio of two relative luminances.
    public static func wcagRatio(_ lhs: Double, _ rhs: Double) -> Double {
        (max(lhs, rhs) + 0.05) / (min(lhs, rhs) + 0.05)
    }

    /// Mean absolute sRGB-encoded difference over the three channels, in 0...255.
    public static func channelError255(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>) -> Double {
        var total = 0.0
        for channel in 0..<3 {
            total += abs(srgbEncode(lhs[channel]) - srgbEncode(rhs[channel]))
        }
        return total / 3 * 255
    }

    /// Linear-interpolated percentile (Hyndman-Fan type 7) of unsorted values.
    public static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = fraction * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let weight = position - Double(lower)
        return sorted[lower] * (1 - weight) + sorted[upper] * weight
    }

    // MARK: Images and lattices

    /// An opaque image as linear-light sRGB, row-major from the top row.
    public struct LinearImage: Sendable {
        public let width: Int
        public let height: Int
        /// Interleaved linear R, G, B.
        public var pixels: [Float]

        public init(width: Int, height: Int, pixels: [Float]) {
            precondition(pixels.count == width * height * 3)
            self.width = width
            self.height = height
            self.pixels = pixels
        }

        public init(width: Int, height: Int, fill: SIMD3<Float>) {
            self.width = width
            self.height = height
            var pixels = [Float](repeating: 0, count: width * height * 3)
            for index in 0..<(width * height) {
                pixels[index * 3] = fill.x
                pixels[index * 3 + 1] = fill.y
                pixels[index * 3 + 2] = fill.z
            }
            self.pixels = pixels
        }

        public func pixel(x: Int, y: Int) -> SIMD3<Double> {
            let offset = (y * width + x) * 3
            return SIMD3(Double(pixels[offset]), Double(pixels[offset + 1]), Double(pixels[offset + 2]))
        }

        public mutating func set(x: Int, y: Int, _ value: SIMD3<Float>) {
            let offset = (y * width + x) * 3
            pixels[offset] = value.x
            pixels[offset + 1] = value.y
            pixels[offset + 2] = value.z
        }
    }

    public enum InstrumentError: Error, Equatable, CustomStringConvertible {
        case cannotDecode(String)
        case notOpaque(String)
        case emptyGrid
        case raggedGrid
        case sizeMismatch(String)
        case heightRule(expected: Double, actual: Int)
        case textMismatch(String)
        case validationFailed(String)

        public var description: String {
            switch self {
            case .cannotDecode(let what): "cannot decode \(what)"
            case .notOpaque(let what): "\(what) has a pixel with alpha below 1"
            case .emptyGrid: "the character grid is empty"
            case .raggedGrid: "the character grid rows differ in length"
            case .sizeMismatch(let what): "image sizes disagree: \(what)"
            case .heightRule(let expected, let actual):
                "render height \(actual) is not ceil(rows x cell height) for a lattice of \(expected) px"
            case .textMismatch(let what): "glyph grids disagree: \(what)"
            case .validationFailed(let what): "instrument validation failed: \(what)"
            }
        }
    }

    /// Decodes an opaque CGImage into linear sRGB by drawing it, colour-matched,
    /// into an 8-bit sRGB bitmap at its own size.
    public static func linearImage(_ image: CGImage, name: String) throws -> LinearImage {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw InstrumentError.cannotDecode(name) }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { throw InstrumentError.cannotDecode(name) }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let lut = (0...255).map { Float(srgbDecode(Double($0) / 255)) }
        var pixels = [Float](repeating: 0, count: width * height * 3)
        for index in 0..<(width * height) {
            guard bytes[index * 4 + 3] == 255 else { throw InstrumentError.notOpaque(name) }
            pixels[index * 3] = lut[Int(bytes[index * 4])]
            pixels[index * 3 + 1] = lut[Int(bytes[index * 4 + 1])]
            pixels[index * 3 + 2] = lut[Int(bytes[index * 4 + 2])]
        }
        return LinearImage(width: width, height: height, pixels: pixels)
    }

    /// A rows x columns partition of an image into equal, possibly fractional,
    /// cell rectangles. Coordinates are pixels from the top-left corner.
    public struct CellLattice: Sendable, Equatable {
        public let columns: Int
        public let rows: Int
        public let originX: Double
        public let originY: Double
        public let cellWidth: Double
        public let cellHeight: Double

        public init(
            columns: Int, rows: Int, originX: Double, originY: Double, cellWidth: Double, cellHeight: Double
        ) {
            self.columns = columns
            self.rows = rows
            self.originX = originX
            self.originY = originY
            self.cellWidth = cellWidth
            self.cellHeight = cellHeight
        }

        /// The source partition: the whole image in equal blocks. The converter
        /// samples a lattice that covers the whole source
        /// (`ASCIIConverter.samplingGeometry`), so equal blocks of the native
        /// image are the source cells.
        public static func source(width: Int, height: Int, columns: Int, rows: Int) -> CellLattice {
            CellLattice(
                columns: columns, rows: rows, originX: 0, originY: 0,
                cellWidth: Double(width) / Double(columns), cellHeight: Double(height) / Double(rows))
        }

        /// The render partition of an exact-width render with
        /// `preserveSourceAspect`: the cell advance is width / columns, the cell
        /// height is the advance times `cellAspect`, and the bitmap height is
        /// the ceiling of rows x cell height. Core Graphics draws rows from the
        /// bottom edge, so the rounding slack sits above row 0.
        public static func render(width: Int, height: Int, columns: Int, rows: Int, cellAspect: Double) throws
            -> CellLattice
        {
            let cellWidth = Double(width) / Double(columns)
            let cellHeight = cellWidth * cellAspect
            let latticeHeight = cellHeight * Double(rows)
            guard Double(height) >= latticeHeight - 1e-6, Double(height) < latticeHeight + 1 else {
                throw InstrumentError.heightRule(expected: latticeHeight, actual: height)
            }
            return CellLattice(
                columns: columns, rows: rows, originX: 0, originY: Double(height) - latticeHeight,
                cellWidth: cellWidth, cellHeight: cellHeight)
        }

        /// The same lattice moved by a fraction of a cell; used only by the
        /// known-wrong registration control.
        public func shifted(byCells dx: Double, _ dy: Double) -> CellLattice {
            CellLattice(
                columns: columns, rows: rows, originX: originX + dx * cellWidth,
                originY: originY + dy * cellHeight, cellWidth: cellWidth, cellHeight: cellHeight)
        }

        /// Area-weighted linear mean of `image` over cell (row, column), with
        /// pixels split exactly at fractional cell edges.
        public func areaMean(_ image: LinearImage, row: Int, column: Int) -> SIMD3<Double> {
            let x0 = originX + Double(column) * cellWidth
            let x1 = x0 + cellWidth
            let y0 = originY + Double(row) * cellHeight
            let y1 = y0 + cellHeight
            let px0 = max(0, Int(x0.rounded(.down)))
            let px1 = min(image.width, Int(x1.rounded(.up)))
            let py0 = max(0, Int(y0.rounded(.down)))
            let py1 = min(image.height, Int(y1.rounded(.up)))
            var sum = SIMD3<Double>(0, 0, 0)
            var weight = 0.0
            guard px0 < px1, py0 < py1 else { return sum }
            for y in py0..<py1 {
                let wy = min(Double(y + 1), y1) - max(Double(y), y0)
                guard wy > 0 else { continue }
                for x in px0..<px1 {
                    let wx = min(Double(x + 1), x1) - max(Double(x), x0)
                    guard wx > 0 else { continue }
                    sum += image.pixel(x: x, y: y) * (wx * wy)
                    weight += wx * wy
                }
            }
            return weight > 0 ? sum / weight : sum
        }

        /// The cell whose rectangle contains the centre of pixel (x, y).
        public func cell(containingPixelX x: Int, y: Int) -> (row: Int, column: Int)? {
            let column = Int(((Double(x) + 0.5 - originX) / cellWidth).rounded(.down))
            let row = Int(((Double(y) + 0.5 - originY) / cellHeight).rounded(.down))
            guard column >= 0, column < columns, row >= 0, row < rows else { return nil }
            return (row, column)
        }
    }

    // MARK: Per-cell measurement

    /// Mask pixels brighter than this encoded value count as glyph pixels.
    public static let glyphMaskThreshold = 0.5
    /// Mask pixels darker than this encoded value count as ground pixels.
    public static let groundMaskThreshold = 0.1

    public struct CellMeasurement: Sendable {
        public let row: Int
        public let column: Int
        public let character: Character
        /// Linear mean of the source cell.
        public let source: SIMD3<Double>
        /// Linear mean of the rendered cell.
        public let rendered: SIMD3<Double>
        /// Linear-light luminance mean of the mask cell: the share of the
        /// cell's light a white glyph on black contributes.
        public let coverage: Double
        /// Linear mean of the rendered pixels the mask marks as glyph.
        public let glyph: SIMD3<Double>?
        /// Linear mean of the rendered pixels the mask marks as ground.
        public let ground: SIMD3<Double>?
        public let glyphPixels: Int
        public let groundPixels: Int

        public var sourceLuminance: Double { FullColorFidelity.luminance(source) }
        public var renderedLuminance: Double { FullColorFidelity.luminance(rendered) }
        public var channelError255: Double { FullColorFidelity.channelError255(rendered, source) }
        public var deltaEOK: Double { FullColorFidelity.deltaEOK(rendered, source) }
        public var contrastDeltaL: Double? {
            guard let glyph, let ground else { return nil }
            return abs(FullColorFidelity.oklab(glyph).x - FullColorFidelity.oklab(ground).x)
        }
        public var contrastWCAG: Double? {
            guard let glyph, let ground else { return nil }
            return FullColorFidelity.wcagRatio(FullColorFidelity.luminance(glyph), FullColorFidelity.luminance(ground))
        }
    }

    /// Validates a rows x columns character grid read from the render's text.
    public static func gridShape(_ grid: [[Character]]) throws -> (rows: Int, columns: Int) {
        guard let first = grid.first, !first.isEmpty else { throw InstrumentError.emptyGrid }
        guard grid.allSatisfy({ $0.count == first.count }) else { throw InstrumentError.raggedGrid }
        return (grid.count, first.count)
    }

    /// Measures every cell of `render` against `source`, using `mask` (a
    /// white-on-black render of the same glyph grid) to locate glyph and ground
    /// pixels. `renderLattice` and `sourceLattice` must share rows and columns.
    public static func measure(
        source: LinearImage, sourceLattice: CellLattice,
        render: LinearImage, mask: LinearImage, renderLattice: CellLattice,
        grid: [[Character]]
    ) throws -> [CellMeasurement] {
        let shape = try gridShape(grid)
        guard sourceLattice.rows == shape.rows, sourceLattice.columns == shape.columns,
            renderLattice.rows == shape.rows, renderLattice.columns == shape.columns
        else {
            throw InstrumentError.textMismatch(
                "grid \(shape.rows)x\(shape.columns), source lattice \(sourceLattice.rows)x\(sourceLattice.columns), render lattice \(renderLattice.rows)x\(renderLattice.columns)"
            )
        }
        guard render.width == mask.width, render.height == mask.height else {
            throw InstrumentError.sizeMismatch(
                "render \(render.width)x\(render.height), mask \(mask.width)x\(mask.height)")
        }

        let cellCount = shape.rows * shape.columns
        var glyphSums = [SIMD3<Double>](repeating: .zero, count: cellCount)
        var groundSums = [SIMD3<Double>](repeating: .zero, count: cellCount)
        var glyphCounts = [Int](repeating: 0, count: cellCount)
        var groundCounts = [Int](repeating: 0, count: cellCount)
        let glyphLinear = srgbDecode(glyphMaskThreshold)
        let groundLinear = srgbDecode(groundMaskThreshold)
        for y in 0..<render.height {
            for x in 0..<render.width {
                guard let cell = renderLattice.cell(containingPixelX: x, y: y) else { continue }
                let index = cell.row * shape.columns + cell.column
                let maskLuminance = luminance(mask.pixel(x: x, y: y))
                if maskLuminance > glyphLinear {
                    glyphSums[index] += render.pixel(x: x, y: y)
                    glyphCounts[index] += 1
                } else if maskLuminance < groundLinear {
                    groundSums[index] += render.pixel(x: x, y: y)
                    groundCounts[index] += 1
                }
            }
        }

        var cells: [CellMeasurement] = []
        cells.reserveCapacity(cellCount)
        for row in 0..<shape.rows {
            for column in 0..<shape.columns {
                let index = row * shape.columns + column
                cells.append(
                    CellMeasurement(
                        row: row, column: column, character: grid[row][column],
                        source: sourceLattice.areaMean(source, row: row, column: column),
                        rendered: renderLattice.areaMean(render, row: row, column: column),
                        coverage: luminance(renderLattice.areaMean(mask, row: row, column: column)),
                        glyph: glyphCounts[index] > 0 ? glyphSums[index] / Double(glyphCounts[index]) : nil,
                        ground: groundCounts[index] > 0 ? groundSums[index] / Double(groundCounts[index]) : nil,
                        glyphPixels: glyphCounts[index],
                        groundPixels: groundCounts[index]
                    ))
            }
        }
        return cells
    }

    /// Mean mask coverage of the space cells under `lattice`: the registration
    /// check. A lattice registered with the render puts almost no ink in space
    /// cells; one that is off by part of a cell picks up its neighbours' ink.
    public static func blankCellInk(mask: LinearImage, lattice: CellLattice, grid: [[Character]]) -> Double? {
        var total = 0.0
        var count = 0
        for (row, characters) in grid.enumerated() {
            for (column, character) in characters.enumerated() where character == " " {
                total += luminance(lattice.areaMean(mask, row: row, column: column))
                count += 1
            }
        }
        return count > 0 ? total / Double(count) : nil
    }

    // MARK: Bands and summaries

    /// Source-brightness band of a cell, by the sRGB-encoded luminance of its
    /// linear mean on a 0...255 scale.
    public enum SourceBand: String, CaseIterable, Sendable {
        case dark = "dark_lt30"
        case mid = "mid_30_220"
        case light = "light_gt220"

        public static func of(sourceLuminance: Double) -> SourceBand {
            let encoded = srgbEncode(sourceLuminance) * 255
            if encoded < 30 { return .dark }
            if encoded > 220 { return .light }
            return .mid
        }
    }

    /// Glyph-coverage band of a cell, by its mask coverage.
    public enum CoverageBand: String, CaseIterable, Sendable {
        case trace = "k_lt0.02"
        case sparse = "k_0.02_0.10"
        case light = "k_0.10_0.20"
        case medium = "k_0.20_0.30"
        case dense = "k_ge0.30"

        public static func of(coverage: Double) -> CoverageBand {
            if coverage < 0.02 { return .trace }
            if coverage < 0.10 { return .sparse }
            if coverage < 0.20 { return .light }
            if coverage < 0.30 { return .medium }
            return .dense
        }
    }

    /// Descriptive cut points for the contrast distribution. They come from the
    /// R-ASKI-107 proposal and are reported, not applied as a verdict.
    public static let deltaLCutPoint = 0.10
    public static let wcagCutPoint = 1.5

    public struct Summary: Sendable, Equatable {
        public var cells: Int
        public var meanSourceLuminance: Double
        public var meanRenderedLuminance: Double
        /// Sum of rendered cell luminance over sum of source cell luminance.
        public var lightKept: Double?
        public var meanChannelError255: Double
        public var meanDeltaEOK: Double
        public var p95DeltaEOK: Double
        public var meanCoverage: Double
        public var contrastCells: Int
        public var meanDeltaL: Double?
        public var p05DeltaL: Double?
        public var medianDeltaL: Double?
        public var shareDeltaLBelowCut: Double?
        public var p05WCAG: Double?
        public var medianWCAG: Double?
        public var shareWCAGBelowCut: Double?
    }

    public static func summarize(_ cells: [CellMeasurement]) -> Summary? {
        guard !cells.isEmpty else { return nil }
        let count = Double(cells.count)
        let sourceLight = cells.reduce(0) { $0 + $1.sourceLuminance }
        let renderedLight = cells.reduce(0) { $0 + $1.renderedLuminance }
        let deltaE = cells.map(\.deltaEOK)
        let deltaL = cells.compactMap(\.contrastDeltaL)
        let wcag = cells.compactMap(\.contrastWCAG)
        func share(_ values: [Double], below cut: Double) -> Double? {
            values.isEmpty ? nil : Double(values.filter { $0 < cut }.count) / Double(values.count)
        }
        return Summary(
            cells: cells.count,
            meanSourceLuminance: sourceLight / count,
            meanRenderedLuminance: renderedLight / count,
            lightKept: sourceLight > 0 ? renderedLight / sourceLight : nil,
            meanChannelError255: cells.reduce(0) { $0 + $1.channelError255 } / count,
            meanDeltaEOK: deltaE.reduce(0, +) / count,
            p95DeltaEOK: percentile(deltaE, 0.95) ?? 0,
            meanCoverage: cells.reduce(0) { $0 + $1.coverage } / count,
            contrastCells: deltaL.count,
            meanDeltaL: deltaL.isEmpty ? nil : deltaL.reduce(0, +) / Double(deltaL.count),
            p05DeltaL: percentile(deltaL, 0.05),
            medianDeltaL: percentile(deltaL, 0.5),
            shareDeltaLBelowCut: share(deltaL, below: deltaLCutPoint),
            p05WCAG: percentile(wcag, 0.05),
            medianWCAG: percentile(wcag, 0.5),
            shareWCAGBelowCut: share(wcag, below: wcagCutPoint)
        )
    }
}
