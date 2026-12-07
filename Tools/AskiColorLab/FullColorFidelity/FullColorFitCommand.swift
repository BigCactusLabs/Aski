import AskiToolSupport
import CoreGraphics
import Foundation
import ImageIO

@_spi(AskiResearch) import Aski

/// ASKI-107 AC#3: the decisive measurement of the research per-cell colour fit
/// (`@_spi(AskiResearch) CellColorFit`) against the frozen rule in
/// docs/Research/2026-12-07-aski107-fullcolor-fit-rule.md; verdict FAIL. Same
/// corpus selection, settings and instrument as the baseline. The control and
/// mask renders go through `aski render`; the fit renders go through the SPI
/// with the same settings, checked against `aski render` without a fit. Every
/// render runs one at a time on the calling thread.
public enum FullColorFit {
    public static let floor = 0.10
    /// The grid stores Float colours; the floor is read from them to this
    /// tolerance.
    public static let floorTolerance = 1e-6
    /// Renderer fidelity: an interior pure-ground or pure-glyph pixel may differ
    /// from the grid colour by at most this many 8-bit levels (one level from
    /// quantising the cell colour when it is drawn, plus the 4x4 reduction's
    /// rounding); an antialiased pixel must lie between the two colours,
    /// widened by the same amount.
    public static let fidelityToleranceLevels = 1.0
    /// Pixels within this distance of a render-lattice cell edge are not
    /// checked: grounds are snapped to whole supersampled pixels and the
    /// lattice edges are fractional.
    public static let fidelityEdgeMargin = 1.0

    public struct Gates: Sendable {
        public var lightKept: Double?
        public var meanChannelError255: Double
        public var meanDeltaEOK: Double
        public var p95DeltaEOK: Double
        public var nonBlankCells: Int
        public var floorViolations: Int
        public var fidelityPixels: Int
        public var fidelityViolations: Int

        public var lightPass: Bool { lightKept.map { $0 >= 0.97 && $0 <= 1.03 } ?? false }
        public var channelPass: Bool { meanChannelError255 <= 4 }
        public var deltaEPass: Bool { meanDeltaEOK <= 0.02 && p95DeltaEOK <= 0.05 }
        public var floorPass: Bool { floorViolations == 0 }
        public var fidelityPass: Bool { fidelityPixels > 0 && fidelityViolations == 0 }
        public var pass: Bool { lightPass && channelPass && deltaEPass && floorPass && fidelityPass }
    }

    public struct FidelityCount: Sendable, Equatable {
        public var groundPixels = 0
        public var glyphPixels = 0
        public var edgePixels = 0
        public var groundViolations = 0
        public var glyphViolations = 0
        public var edgeViolations = 0
        public var checked: Int { groundPixels + glyphPixels + edgePixels }
        public var violations: Int { groundViolations + glyphViolations + edgeViolations }
    }

    typealias Fidelity = FullColorFidelity
    typealias Baseline = FullColorBaseline

    // MARK: Entry point

    /// Returns the verdict string: PASS, FAIL or INCONCLUSIVE.
    public static func run(
        corpusRoot: String, outputDirectory: String, gitSHA: String, baselineSummary: String
    ) throws -> String {
        let output = URL(fileURLWithPath: outputDirectory)
        let renders = output.appendingPathComponent("renders")
        let cellsDirectory = output.appendingPathComponent("cells")
        let validationDirectory = output.appendingPathComponent("validation")
        for directory in [output, renders, cellsDirectory, validationDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        var renderHashes: [String: String] = [:]
        var validation = try Baseline.validate(directory: validationDirectory, hashes: &renderHashes)
        validation += try validateFit(directory: validationDirectory)
        try Baseline.writeValidation(validation, to: output.appendingPathComponent("validation.csv"))
        for row in validation {
            print("validation \(row.pass ? "PASS" : "FAIL") \(row.caseID) \(row.quantity) observed \(row.observed)")
        }
        guard validation.allSatisfy(\.pass) else {
            try writeVerdict("INCONCLUSIVE", reason: "instrument validation failed", to: output)
            return "INCONCLUSIVE"
        }

        let corpus = try Baseline.scanCorpus(root: URL(fileURLWithPath: corpusRoot))
        try Baseline.writeSelection(corpus, to: output.appendingPathComponent("selection.csv"))
        let baselineRows = try readBaselineBlackRows(baselineSummary)

        var summaryRows: [[String]] = []
        var gateRows: [[String]] = []
        var controlMismatches: [String] = []
        var instrumentFailures: [String] = []
        var allPass = true
        for entry in corpus where entry.role != nil {
            let path = URL(fileURLWithPath: corpusRoot).appendingPathComponent(entry.relativePath).path
            let role = entry.role ?? ""
            let source = try Baseline.nativeSource(path: path)
            let mask = try Baseline.render(
                input: path, palette: "monochrome", background: Baseline.maskGround,
                name: "\(entry.stem)-mask-monochrome-black", directory: renders, hashes: &renderHashes)
            let shape = try Fidelity.gridShape(mask.grid)
            let sourceLattice = Fidelity.CellLattice.source(
                width: source.width, height: source.height, columns: shape.columns, rows: shape.rows)
            let renderLattice = try Fidelity.CellLattice.render(
                width: mask.image.width, height: mask.image.height, columns: shape.columns, rows: shape.rows,
                cellAspect: Baseline.cellAspect)
            let blankInk = Fidelity.blankCellInk(mask: mask.image, lattice: renderLattice, grid: mask.grid)

            func measured(_ name: String, label: String, rendered: Baseline.Rendered) throws -> Fidelity.Summary? {
                guard rendered.grid == mask.grid else {
                    throw Fidelity.InstrumentError.textMismatch("\(entry.stem) \(name): glyphs differ from the mask render")
                }
                let cells = try Fidelity.measure(
                    source: source, sourceLattice: sourceLattice, render: rendered.image, mask: mask.image,
                    renderLattice: renderLattice, grid: mask.grid)
                try Baseline.writeCells(cells, to: cellsDirectory.appendingPathComponent("\(entry.stem)-\(name).csv"))
                let rows = Baseline.summaryRowsFor(
                    cells: cells, gitSHA: gitSHA, image: entry.stem, role: role, ground: label, blankInk: blankInk)
                summaryRows += rows
                if label == "black" {
                    // Control: must reproduce the committed baseline rows.
                    for row in rows {
                        let key = row.dropFirst().joined(separator: ",")
                        if !baselineRows.contains(key) { controlMismatches.append("\(entry.stem): \(row[4]) \(row[5])") }
                    }
                }
                return Fidelity.summarize(cells)
            }

            let control = try measured(
                "fullcolor-black", label: "black",
                rendered: try Baseline.render(
                    input: path, palette: "fullColor", background: "#000000", name: "\(entry.stem)-fullcolor-black",
                    directory: renders, hashes: &renderHashes))

            // The fit runs through the research SPI with the settings
            // `aski render` uses. The same SPI path without a fit must
            // reproduce the `aski render` control PNG.
            let spiControl = try rgbaBytes(render(try spiConversion(path: path, fit: nil).grid))
            let cliControl = try rgbaBytes(pngAt: renders.appendingPathComponent("\(entry.stem)-fullcolor-black.png"))
            let perCell = try spiConversion(path: path, fit: Self.fit(.perCell))
            let flatSPI = try spiConversion(
                path: path, fit: Self.fit(.flat(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))))
            if perCell.grid.cells.map({ $0.map(\.character) }) != mask.grid || spiControl != cliControl {
                instrumentFailures.append("\(entry.stem): research SPI path does not reproduce the aski render PNG")
            }
            let fitImage = render(perCell.grid)
            let spiRender = try rgbaBytes(fitImage)
            let fit = try measured(
                "fit-per-cell", label: "fit-per-cell",
                rendered: try written(
                    fitImage, grid: perCell.grid, name: "\(entry.stem)-fit-per-cell", directory: renders,
                    hashes: &renderHashes))
            let flat = try measured(
                "fit-flat-black", label: "fit-flat-black",
                rendered: try written(
                    render(flatSPI.grid), grid: flatSPI.grid, name: "\(entry.stem)-fit-flat-black", directory: renders,
                    hashes: &renderHashes))
            let floorCount = floorViolations(grid: perCell.grid, outcomes: perCell.outcomes)
            let fidelity = try fidelityCheck(
                grid: perCell.grid, colour: spiRender, width: mask.image.width, height: mask.image.height,
                lattice: renderLattice)
            guard let fit, let control else { throw Fidelity.InstrumentError.emptyGrid }
            let gates = Gates(
                lightKept: fit.lightKept, meanChannelError255: fit.meanChannelError255,
                meanDeltaEOK: fit.meanDeltaEOK, p95DeltaEOK: fit.p95DeltaEOK, nonBlankCells: floorCount.nonBlank,
                floorViolations: floorCount.violations, fidelityPixels: fidelity.checked,
                fidelityViolations: fidelity.violations)
            allPass = allPass && gates.pass
            let shares = outcomeShares(perCell.outcomes)
            let flatShares = outcomeShares(flatSPI.outcomes)
            gateRows.append([
                gitSHA, entry.stem, role, Baseline.format(control.lightKept), Baseline.format(gates.lightKept),
                Baseline.format(gates.meanChannelError255), Baseline.format(gates.meanDeltaEOK),
                Baseline.format(gates.p95DeltaEOK), String(gates.nonBlankCells), String(gates.floorViolations),
                String(fidelity.groundPixels), String(fidelity.glyphPixels), String(fidelity.edgePixels),
                String(fidelity.groundViolations), String(fidelity.glyphViolations), String(fidelity.edgeViolations),
                Baseline.format(shares[.exact]), Baseline.format(shares[.floorBinding]),
                Baseline.format(shares[.drifted]), Baseline.format(shares[.blank]),
                Baseline.format(fit.medianDeltaL), Baseline.format(fit.shareDeltaLBelowCut),
                Baseline.format(flat?.lightKept), Baseline.format(flat?.meanChannelError255),
                Baseline.format(flat?.meanDeltaEOK), Baseline.format(flatShares[.drifted]),
                Baseline.format(flatShares[.floorUnmet]),
                String(gates.lightPass), String(gates.channelPass), String(gates.deltaEPass), String(gates.floorPass),
                String(gates.fidelityPass), String(gates.pass),
            ])
            print(
                "\(entry.stem): light kept \(Baseline.format(control.lightKept)) -> \(Baseline.format(gates.lightKept)), channel error \(Baseline.format(gates.meanChannelError255)), dE \(Baseline.format(gates.meanDeltaEOK)) p95 \(Baseline.format(gates.p95DeltaEOK)), floor violations \(gates.floorViolations), fidelity violations \(fidelity.violations)/\(fidelity.checked), pass \(gates.pass)"
            )
        }
        try Baseline.writeCSV(
            header: Baseline.summaryHeader, rows: summaryRows, to: output.appendingPathComponent("summary.csv"))
        try Baseline.writeCSV(header: gateHeader, rows: gateRows, to: output.appendingPathComponent("gates.csv"))
        try StableJSON.write(
            RunRecord(
                command: "xcrun swift run -c release aski lab color \(Baseline.commandName) --cell-color-fit --corpus-root <corpus-root> --output-dir <new-output-dir>",
                askiGitSHA: gitSHA, operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                renders: "serial, one at a time on one thread", renderSHA256: renderHashes),
            to: output.appendingPathComponent("run.json"))

        let verdict: String
        let reason: String
        if !controlMismatches.isEmpty {
            verdict = "INCONCLUSIVE"
            reason = "control does not reproduce the baseline: " + controlMismatches.joined(separator: "; ")
        } else if !instrumentFailures.isEmpty {
            verdict = "INCONCLUSIVE"
            reason = instrumentFailures.joined(separator: "; ")
        } else {
            verdict = allPass ? "PASS" : "FAIL"
            reason = allPass ? "every gate passed on every decisive image" : "at least one gate failed"
        }
        try writeVerdict(verdict, reason: reason, to: output)
        print("verdict \(verdict): \(reason)")
        return verdict
    }

    static let gateHeader = [
        "aski_git_sha", "image", "role", "control_light_kept", "light_kept", "mean_channel_error_255",
        "mean_delta_e_ok", "p95_delta_e_ok", "non_blank_cells", "floor_violations", "fidelity_ground_pixels",
        "fidelity_glyph_pixels", "fidelity_edge_pixels", "fidelity_ground_violations", "fidelity_glyph_violations",
        "fidelity_edge_violations", "share_exact", "share_floor_binding", "share_drifted", "share_blank",
        "pixel_median_delta_l_ok", "pixel_share_delta_l_ok_lt_0_10", "flat_light_kept", "flat_mean_channel_error_255",
        "flat_mean_delta_e_ok", "flat_share_drifted", "flat_share_floor_unmet", "pass_light", "pass_channel_error",
        "pass_delta_e", "pass_floor", "pass_fidelity", "pass",
    ]

    struct RunRecord: Encodable {
        let command: String
        let askiGitSHA: String
        let operatingSystem: String
        let renders: String
        let renderSHA256: [String: String]
    }

    static func writeVerdict(_ verdict: String, reason: String, to output: URL) throws {
        try "\(verdict)\n\(reason)\n".write(
            to: output.appendingPathComponent("verdict.txt"), atomically: true, encoding: .utf8)
    }

    /// The baseline's #000000 summary rows without the SHA column.
    static func readBaselineBlackRows(_ path: String) throws -> Set<String> {
        let lines = try String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8).components(separatedBy: "\n")
        var rows = Set<String>()
        for line in lines.dropFirst() where !line.isEmpty {
            let fields = line.components(separatedBy: ",")
            guard fields.count > 3, fields[3] == "black" else { continue }
            rows.insert(fields.dropFirst().joined(separator: ","))
        }
        guard !rows.isEmpty else {
            throw Fidelity.InstrumentError.validationFailed("no #000000 rows in baseline summary \(path)")
        }
        return rows
    }

    // MARK: Research SPI conversion and rendering

    static func fit(_ ground: CellColorFit.Ground) -> CellColorFit {
        CellColorFit(ground: ground, font: .system(size: 10), preserveSourceAspect: true)
    }

    /// The conversion `aski render` runs for the baseline settings, with the
    /// research fit applied through the SPI that also reports outcomes. With
    /// `fit` nil it is the plain conversion and reports no outcomes.
    static func spiConversion(path: String, fit: CellColorFit?) throws -> (
        grid: ASCIIGrid, outcomes: [[CellColorFitOutcome]]
    ) {
        var converter = ASCIIConverter(
            characterSet: Charset.standard.characterSet, palette: BuiltInPalette.fullColor,
            algorithm: .logPolar, options: RenderingOptions(coverage: 0))
        converter.cellColorFit = fit
        let image = try DemoImageIO.loadThumbnailForConversion(
            at: path, columns: Baseline.columns, converter: converter)
        guard let fit else { return (converter.convert(image, columns: Baseline.columns), []) }
        return converter.convertReportingCellColorFit(image, columns: Baseline.columns, fit: fit)
    }

    /// Writes an SPI render as `aski render` writes its PNG, records its hash,
    /// and reads it back for measurement.
    static func written(
        _ image: CGImage, grid: ASCIIGrid, name: String, directory: URL, hashes: inout [String: String]
    ) throws -> Baseline.Rendered {
        let data = try DemoImageIO.encodePNG(image)
        let png = directory.appendingPathComponent("\(name).png")
        try data.write(to: png)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Fidelity.InstrumentError.cannotDecode(name) }
        guard decoded.width == Baseline.targetWidth else {
            throw Fidelity.InstrumentError.sizeMismatch("\(name) is \(decoded.width) px wide")
        }
        hashes[png.lastPathComponent] = Baseline.sha256(data)
        return Baseline.Rendered(
            image: try Fidelity.linearImage(decoded, name: name), grid: grid.cells.map { $0.map(\.character) })
    }

    static func render(_ grid: ASCIIGrid) -> CGImage {
        grid.renderImage(
            font: .system(size: 10), backgroundColor: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
            targetPixelWidth: Baseline.targetWidth, preserveSourceAspect: true)
    }

    struct RGBA: Equatable {
        let width: Int
        let height: Int
        let bytes: [UInt8]
    }

    static func rgbaBytes(_ image: CGImage) throws -> RGBA {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let data = { () -> UnsafeMutableRawPointer? in
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return context.data
            }()
        else { throw Fidelity.InstrumentError.cannotDecode("render bitmap") }
        let pointer = data.assumingMemoryBound(to: UInt8.self)
        return RGBA(
            width: image.width, height: image.height,
            bytes: Array(UnsafeBufferPointer(start: pointer, count: image.width * image.height * 4)))
    }

    static func rgbaBytes(pngAt url: URL) throws -> RGBA {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Fidelity.InstrumentError.cannotDecode(url.lastPathComponent) }
        return try rgbaBytes(image)
    }

    // MARK: Gates

    static func lightness(encoded: SIMD3<Float>) -> Double {
        Fidelity.oklab(
            SIMD3(
                Fidelity.srgbDecode(Double(encoded.x)), Fidelity.srgbDecode(Double(encoded.y)),
                Fidelity.srgbDecode(Double(encoded.z)))
        ).x
    }

    /// Non-blank cells (any glyph ink) whose stored glyph colour is not at
    /// least `floor` lighter than the stored ground colour, within
    /// `floorTolerance`. A non-blank cell without a ground is a violation.
    static func floorViolations(grid: ASCIIGrid, outcomes: [[CellColorFitOutcome]]) -> (
        nonBlank: Int, violations: Int
    ) {
        var nonBlank = 0
        var violations = 0
        for (rowIndex, (row, rowOutcomes)) in zip(grid.cells, outcomes).enumerated() {
            for (columnIndex, (cell, outcome)) in zip(row, rowOutcomes).enumerated() where outcome != .blank {
                nonBlank += 1
                guard let ground = grid.cellGrounds?[rowIndex][columnIndex] else {
                    violations += 1
                    continue
                }
                if lightness(encoded: cell.displayColor) - lightness(encoded: ground) < floor - floorTolerance {
                    violations += 1
                }
            }
        }
        return (nonBlank, violations)
    }

    static func outcomeShares(_ outcomes: [[CellColorFitOutcome]]) -> [CellColorFitOutcome: Double] {
        let flat = outcomes.flatMap { $0 }
        guard !flat.isEmpty else { return [:] }
        var counts: [CellColorFitOutcome: Int] = [:]
        for outcome in flat { counts[outcome, default: 0] += 1 }
        var shares: [CellColorFitOutcome: Double] = [:]
        for outcome in [CellColorFitOutcome.blank, .exact, .floorBinding, .drifted, .floorUnmet] {
            shares[outcome] = Double(counts[outcome] ?? 0) / Double(flat.count)
        }
        return shares
    }

    /// Checks `colour` (the grid's render) pixel by pixel against the grid's
    /// stored colours, using a white-glyph, black-ground render of the same
    /// grid to classify pixels. Only pixels at least `fidelityEdgeMargin` inside
    /// their lattice cell are checked. A pixel whose mask value is 0 must equal
    /// the ground colour and one whose mask value is 255 the glyph colour, each
    /// within `fidelityToleranceLevels`; any other mask value must lie between
    /// the two colours, widened by the same tolerance.
    static func fidelityCheck(
        grid: ASCIIGrid, colour: RGBA, width: Int, height: Int, lattice: Fidelity.CellLattice
    ) throws -> FidelityCount {
        let maskGrid = ASCIIGrid(
            cells: grid.cells.map { row in
                row.map {
                    ASCIICell(
                        character: $0.character, displayColor: SIMD3(1, 1, 1), alpha: $0.alpha,
                        brightness: $0.brightness, coverage: $0.coverage)
                }
            }, colorSpace: grid.colorSpace, composition: grid.composition,
            cellGrounds: grid.cellGrounds?.map { row in row.map { _ in SIMD3(0, 0, 0) } })
        let mask = try rgbaBytes(render(maskGrid))
        guard mask.width == width, mask.height == height, colour.width == width, colour.height == height else {
            throw Fidelity.InstrumentError.sizeMismatch("fidelity renders differ in size")
        }
        return fidelityCount(grid: grid, colour: colour, mask: mask, lattice: lattice)
    }

    static func fidelityCount(grid: ASCIIGrid, colour: RGBA, mask: RGBA, lattice: Fidelity.CellLattice)
        -> FidelityCount
    {
        var count = FidelityCount()
        let tolerance = fidelityToleranceLevels
        func maskValue(_ x: Int, _ y: Int) -> UInt8 { mask.bytes[(y * mask.width + x) * 4] }
        for y in 0..<colour.height {
            for x in 0..<colour.width {
                guard let cell = lattice.cell(containingPixelX: x, y: y) else { continue }
                let x0 = lattice.originX + Double(cell.column) * lattice.cellWidth
                let y0 = lattice.originY + Double(cell.row) * lattice.cellHeight
                guard Double(x) >= x0 + fidelityEdgeMargin,
                    Double(x + 1) <= x0 + lattice.cellWidth - fidelityEdgeMargin,
                    Double(y) >= y0 + fidelityEdgeMargin,
                    Double(y + 1) <= y0 + lattice.cellHeight - fidelityEdgeMargin
                else { continue }
                let stored = grid.cells[cell.row][cell.column]
                guard let ground = grid.cellGrounds?[cell.row][cell.column] else { continue }
                let glyph = stored.displayColor
                let value = maskValue(x, y)
                let offset = (y * colour.width + x) * 4
                func level(_ channel: Int) -> Double { Double(colour.bytes[offset + channel]) }
                if value == 0 {
                    count.groundPixels += 1
                    if (0..<3).contains(where: { abs(level($0) - Double(ground[$0]) * 255) > tolerance }) {
                        count.groundViolations += 1
                    }
                } else if value == 255 {
                    count.glyphPixels += 1
                    if (0..<3).contains(where: { abs(level($0) - Double(glyph[$0]) * 255) > tolerance }) {
                        count.glyphViolations += 1
                    }
                } else {
                    count.edgePixels += 1
                    let outside = (0..<3).contains { channel in
                        let low = Double(min(glyph[channel], ground[channel])) * 255 - tolerance
                        let high = Double(max(glyph[channel], ground[channel])) * 255 + tolerance
                        return level(channel) < low || level(channel) > high
                    }
                    if outside { count.edgeViolations += 1 }
                }
            }
        }
        return count
    }

    // MARK: Validation

    /// Fit-specific instrument cases on synthetic grids: the floor check and
    /// the renderer-fidelity check each pass a correct case and flag a
    /// known-wrong one.
    static func validateFit(directory: URL) throws -> [Baseline.ValidationRow] {
        var rows: [Baseline.ValidationRow] = []
        func add(_ caseID: String, _ quantity: String, _ expected: String, _ observed: Int, _ pass: Bool) {
            rows.append(.init(caseID: caseID, quantity: quantity, expected: expected, observed: String(observed), pass: pass))
        }
        // Achromatic OKLab L is the cube root of linear luminance: ground L 0.5,
        // glyphs at L 0.62 (passes) and 0.55 (below the floor).
        func encoded(_ linear: Double) -> Float { Float(Fidelity.srgbEncode(linear)) }
        let ground = SIMD3<Float>(repeating: encoded(0.125))
        let good = SIMD3<Float>(repeating: encoded(0.62 * 0.62 * 0.62))
        let bad = SIMD3<Float>(repeating: encoded(0.55 * 0.55 * 0.55))
        func pair(_ glyph: SIMD3<Float>) -> ASCIIGrid {
            ASCIIGrid(
                cells: [[ASCIICell(character: "#", displayColor: glyph, alpha: 1, brightness: 0.5)]], colorSpace: .sRGB,
                cellGrounds: [[ground]])
        }
        let goodFloor = floorViolations(grid: pair(good), outcomes: [[.exact]])
        add("fit-floor-good-pair", "floor violations", "0", goodFloor.violations, goodFloor.violations == 0)
        let badFloor = floorViolations(grid: pair(bad), outcomes: [[.exact]])
        add("known-wrong-fit-floor-pair", "floor violations", "1 (flagged)", badFloor.violations, badFloor.violations == 1)

        // Renderer fidelity on a synthetic grid at the decisive geometry.
        let glyphs: [Character] = ["#", "o", "@", ".", " ", "x", "%", "-"]
        var gridCells: [[ASCIICell]] = []
        var gridGrounds: [[SIMD3<Float>]] = []
        for row in 0..<4 {
            gridCells.append(
                (0..<Baseline.columns).map { column in
                    let t = Float(column) / Float(Baseline.columns)
                    return ASCIICell(
                        character: glyphs[(row * 3 + column) % glyphs.count],
                        displayColor: SIMD3(0.4 + 0.6 * t, 0.9 - 0.3 * t, 0.5 + 0.1 * Float(row)), alpha: 1,
                        brightness: 0.5)
                })
            gridGrounds.append(
                (0..<Baseline.columns).map { column in
                    let t = Float(column) / Float(Baseline.columns)
                    return SIMD3(0.1 * t, 0.3 - 0.2 * t, 0.05 * Float(row))
                })
        }
        let grid = ASCIIGrid(cells: gridCells, colorSpace: .sRGB, cellGrounds: gridGrounds)
        let colour = try rgbaBytes(render(grid))
        let lattice = try Fidelity.CellLattice.render(
            width: colour.width, height: colour.height, columns: Baseline.columns, rows: gridCells.count,
            cellAspect: Baseline.cellAspect)
        let correct = try fidelityCheck(
            grid: grid, colour: colour, width: colour.width, height: colour.height, lattice: lattice)
        add(
            "fit-fidelity-synthetic-grid", "violations (checked \(correct.checked))", "0", correct.violations,
            correct.violations == 0 && correct.groundPixels > 0 && correct.glyphPixels > 0 && correct.edgePixels > 0)
        // Known wrong: the same render checked against grounds 3 levels off.
        let shifted = ASCIIGrid(
            cells: gridCells, colorSpace: .sRGB,
            cellGrounds: gridGrounds.map { row in row.map { $0 + SIMD3(repeating: 3.0 / 255) } })
        let wrong = try fidelityCheck(
            grid: shifted, colour: colour, width: colour.width, height: colour.height, lattice: lattice)
        add(
            "known-wrong-fit-fidelity-shifted-ground", "ground violations", "all ground pixels (flagged)",
            wrong.groundViolations, wrong.groundViolations == wrong.groundPixels && wrong.groundPixels > 0)

        // The SPI conversion path, without a fit, reproduces aski render on a
        // synthetic ramp.
        let ramp = directory.appendingPathComponent("ramp-fit.png")
        var image = Fidelity.LinearImage(width: 660, height: 440, fill: .zero)
        for y in 0..<440 {
            for x in 0..<660 {
                image.set(x: x, y: y, SIMD3(Float(x) / 660, Float(y) / 440, 0.3))
            }
        }
        try Baseline.writePNG(image, to: ramp)
        var hashes: [String: String] = [:]
        _ = try Baseline.render(
            input: ramp.path, palette: "fullColor", background: "#000000", name: "ramp-default",
            directory: directory, hashes: &hashes)
        let cli = try rgbaBytes(pngAt: directory.appendingPathComponent("ramp-default.png"))
        let spi = try rgbaBytes(render(try spiConversion(path: ramp.path, fit: nil).grid))
        add("spi-path-reproduces-cli", "PNG pixels equal", "1", cli == spi ? 1 : 0, cli == spi)
        return rows
    }
}
