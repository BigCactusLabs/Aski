import AskiToolSupport
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

@_spi(AskiResearch) import Aski

/// ASKI-107 AC#1: baseline light, colour and contrast measurement of
/// `aski render --palette fullColor` on committed corpus images. The protocol
/// (selection rule, settings, composition policy, metrics, validation) is in
/// docs/Research/2026-11-30-aski107-fullcolor-tone-baseline.md.
public enum FullColorBaseline {
    public static let commandName = "fullcolor-baseline"
    public static let columns = 132
    public static let targetWidth = 1760
    public static let grounds: [(name: String, hex: String)] = [("black", "#000000"), ("white", "#FFFFFF")]
    public static let maskGround = "#000000"
    public static let selectedPerEnd = 2
    public static let excludedStrata: Set<String> = ["line-art"]
    /// The exact-width renderer's cell height over cell advance under
    /// `preserveSourceAspect` (`ImageRenderer.renderGeometry`).
    public static var cellAspect: Double { Double(ASCIITileShape.wide.sourceCellHeightOverWidth) }

    typealias Fidelity = FullColorFidelity
    typealias LinearImage = FullColorFidelity.LinearImage

    // MARK: Entry point

    public static func run(corpusRoot: String, outputDirectory: String, gitSHA: String) throws -> Bool {
        let output = URL(fileURLWithPath: outputDirectory)
        let renders = output.appendingPathComponent("renders")
        let cellsDirectory = output.appendingPathComponent("cells")
        let validationDirectory = output.appendingPathComponent("validation")
        for directory in [output, renders, cellsDirectory, validationDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let converter = ASCIIConverter(
            characterSet: Charset.standard.characterSet, palette: BuiltInPalette.fullColor,
            algorithm: .logPolar, options: RenderingOptions(coverage: 0))
        guard converter.composition == .encodedDisplay8Bit else {
            throw Fidelity.InstrumentError.validationFailed("aski render no longer composes in encodedDisplay8Bit")
        }

        var renderHashes: [String: String] = [:]
        let validation = try validate(directory: validationDirectory, hashes: &renderHashes)
        try writeValidation(validation, to: output.appendingPathComponent("validation.csv"))
        let validationPassed = validation.allSatisfy(\.pass)
        for row in validation {
            print("validation \(row.pass ? "PASS" : "FAIL") \(row.caseID) \(row.quantity) observed \(row.observed)")
        }
        guard validationPassed else { return false }

        let corpus = try scanCorpus(root: URL(fileURLWithPath: corpusRoot))
        try writeSelection(corpus, to: output.appendingPathComponent("selection.csv"))

        var summaryRows: [[String]] = []
        var inputs: [RunRecord.Input] = []
        for entry in corpus where entry.role != nil {
            let path = URL(fileURLWithPath: corpusRoot).appendingPathComponent(entry.relativePath).path
            inputs.append(.init(path: entry.relativePath, sha256: entry.sha256, role: entry.role ?? ""))
            let source = try nativeSource(path: path)
            let mask = try render(
                input: path, palette: "monochrome", background: maskGround,
                name: "\(entry.stem)-mask-monochrome-black", directory: renders, hashes: &renderHashes)
            let shape = try Fidelity.gridShape(mask.grid)
            let thumbnail = try DemoImageIO.loadThumbnailForConversion(
                at: path, columns: columns, converter: converter)
            guard let geometry = converter.samplingGeometry(thumbnail, columns: columns),
                geometry.rows == shape.rows, geometry.columns == shape.columns
            else {
                throw Fidelity.InstrumentError.textMismatch("\(entry.stem): rendered grid differs from samplingGeometry")
            }
            let sourceLattice = Fidelity.CellLattice.source(
                width: source.width, height: source.height, columns: shape.columns, rows: shape.rows)
            let renderLattice = try Fidelity.CellLattice.render(
                width: mask.image.width, height: mask.image.height, columns: shape.columns, rows: shape.rows,
                cellAspect: cellAspect)
            let blankInk = Fidelity.blankCellInk(mask: mask.image, lattice: renderLattice, grid: mask.grid)

            for ground in grounds {
                let rendered = try render(
                    input: path, palette: "fullColor", background: ground.hex,
                    name: "\(entry.stem)-fullcolor-\(ground.name)", directory: renders, hashes: &renderHashes)
                guard rendered.grid == mask.grid else {
                    throw Fidelity.InstrumentError.textMismatch("\(entry.stem): fullColor and monochrome glyphs differ")
                }
                let cells = try Fidelity.measure(
                    source: source, sourceLattice: sourceLattice, render: rendered.image, mask: mask.image,
                    renderLattice: renderLattice, grid: mask.grid)
                try writeCells(
                    cells, to: cellsDirectory.appendingPathComponent("\(entry.stem)-\(ground.name).csv"))
                summaryRows += summaryRowsFor(
                    cells: cells, gitSHA: gitSHA, image: entry.stem, role: entry.role ?? "",
                    ground: ground.name, blankInk: blankInk)
                if let all = Fidelity.summarize(cells) {
                    print(
                        "\(entry.stem) \(ground.name): light kept \(format(all.lightKept)), channel error \(format(all.meanChannelError255)), mean dE \(format(all.meanDeltaEOK))"
                    )
                }
            }
        }
        try writeCSV(
            header: summaryHeader, rows: summaryRows, to: output.appendingPathComponent("summary.csv"))

        let record = RunRecord(
            command: "xcrun swift run -c release aski lab color \(commandName) --corpus-root <corpus-root> --output-dir <new-output-dir>",
            askiGitSHA: gitSHA,
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            settings: .init(
                columns: columns, width: targetWidth, charset: "standard", algorithm: "logPolar",
                palette: "fullColor", grounds: grounds.map(\.hex), maskPalette: "monochrome",
                maskGround: maskGround, preserveAspect: true, composition: "encodedDisplay8Bit",
                targetWidthResample: "supersample factor 4, 4x4 linear-light reduction",
                cellAspect: cellAspect),
            inputs: inputs,
            renderSHA256: renderHashes)
        try StableJSON.write(record, to: output.appendingPathComponent("run.json"))
        return true
    }

    // MARK: Rendering through aski render

    struct Rendered {
        let image: LinearImage
        let grid: [[Character]]
    }

    /// Runs the shipped `aski render` argument path in process, then reads the
    /// PNG and text it wrote back from disk.
    static func render(
        input: String, palette: String, background: String, name: String, directory: URL,
        hashes: inout [String: String], extraArguments: [String] = []
    ) throws -> Rendered {
        let png = directory.appendingPathComponent("\(name).png")
        let text = directory.appendingPathComponent("\(name).txt")
        let arguments = try RenderArguments.parse(
            [
                input, "--columns", String(columns), "--palette", palette, "--background", background,
                "--render-png", png.path, "--width", String(targetWidth), "--output", text.path,
            ] + extraArguments)
        var messages = ""
        let status = arguments.execute(standardOutput: { _ in }, standardError: { messages += $0 })
        guard status == .success else {
            throw Fidelity.InstrumentError.validationFailed("aski render \(name) exited \(status.rawValue): \(messages)")
        }
        let data = try Data(contentsOf: png)
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
        else { throw Fidelity.InstrumentError.cannotDecode(name) }
        guard image.width == targetWidth else {
            throw Fidelity.InstrumentError.sizeMismatch("\(name) is \(image.width) px wide")
        }
        guard let spaceName = image.colorSpace?.name, spaceName == CGColorSpace.sRGB else {
            throw Fidelity.InstrumentError.cannotDecode("\(name): PNG is not tagged sRGB")
        }
        hashes[png.lastPathComponent] = sha256(data)
        return Rendered(
            image: try Fidelity.linearImage(image, name: name),
            grid: parseGrid(try String(contentsOf: text, encoding: .utf8)))
    }

    static func parseGrid(_ text: String) -> [[Character]] {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines.map { Array($0) }
    }

    /// The native source at full resolution. Corpus images carry no EXIF
    /// rotation; one that does is refused rather than measured in the wrong
    /// orientation.
    static func nativeSource(path: String) throws -> LinearImage {
        guard let imageSource = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
        else { throw Fidelity.InstrumentError.cannotDecode(path) }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        if let orientation = properties?[kCGImagePropertyOrientation] as? NSNumber, orientation.intValue != 1 {
            throw Fidelity.InstrumentError.cannotDecode("\(path) has EXIF orientation \(orientation.intValue)")
        }
        return try Fidelity.linearImage(image, name: path)
    }

    // MARK: Corpus selection

    public struct CorpusEntry: Sendable {
        public let corpus: String
        public let stem: String
        public let relativePath: String
        public let sha256: String
        public let colorModel: String
        public let stratum: String
        public let width: Int
        public let height: Int
        public let meanLuminance: Double
        public var exclusion: String?
        public var rank: Int?
        public var role: String?
    }

    /// Every image under `<root>/<corpus>/assets`, in path order, with the
    /// selection rule applied: drop repeated bytes, single-channel images and
    /// the line-art stratum, rank the rest by mean linear luminance, and take
    /// the top and bottom `selectedPerEnd`.
    public static func scanCorpus(root: URL) throws -> [CorpusEntry] {
        let manager = FileManager.default
        let corpora = try manager.contentsOfDirectory(atPath: root.path).sorted()
        var entries: [CorpusEntry] = []
        var seen: [String: String] = [:]
        for corpus in corpora {
            let assets = root.appendingPathComponent(corpus).appendingPathComponent("assets")
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: assets.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                continue
            }
            let strata = try readStrata(root.appendingPathComponent(corpus).appendingPathComponent("assets.csv"))
            let files = try manager.contentsOfDirectory(atPath: assets.path).sorted()
                .filter { ["jpg", "jpeg", "png"].contains(($0 as NSString).pathExtension.lowercased()) }
            for fileName in files {
                let url = assets.appendingPathComponent(fileName)
                let data = try Data(contentsOf: url)
                let hash = sha256(data)
                let stem = (fileName as NSString).deletingPathExtension
                let relativePath = "\(corpus)/assets/\(fileName)"
                guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
                    let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
                else { throw Fidelity.InstrumentError.cannotDecode(relativePath) }
                let model = image.colorSpace?.model ?? .unknown
                let modelLabel: String =
                    switch model {
                    case .rgb: "rgb"
                    case .monochrome: "gray"
                    default: "other"
                    }
                let linear = try nativeSource(path: url.path)
                var luminanceSum = 0.0
                for y in 0..<linear.height {
                    for x in 0..<linear.width {
                        luminanceSum += Fidelity.luminance(linear.pixel(x: x, y: y))
                    }
                }
                let stratum = strata[stem] ?? "unknown"
                var exclusion: String?
                if let first = seen[hash] {
                    exclusion = "duplicate of \(first)"
                } else if model != .rgb {
                    exclusion = "not rgb"
                } else if excludedStrata.contains(stratum) {
                    exclusion = "stratum \(stratum)"
                }
                if seen[hash] == nil { seen[hash] = relativePath }
                entries.append(
                    CorpusEntry(
                        corpus: corpus, stem: stem, relativePath: relativePath, sha256: hash,
                        colorModel: modelLabel, stratum: stratum, width: image.width, height: image.height,
                        meanLuminance: luminanceSum / Double(linear.width * linear.height),
                        exclusion: exclusion, rank: nil, role: nil))
            }
        }
        return applySelection(entries)
    }

    /// Ranks eligible entries by mean luminance, brightest first (ties by
    /// path), and marks the `selectedPerEnd` at each end.
    public static func applySelection(_ entries: [CorpusEntry]) -> [CorpusEntry] {
        var result = entries
        let eligible = result.indices.filter { result[$0].exclusion == nil }
            .sorted {
                result[$0].meanLuminance != result[$1].meanLuminance
                    ? result[$0].meanLuminance > result[$1].meanLuminance
                    : result[$0].relativePath < result[$1].relativePath
            }
        for (rank, index) in eligible.enumerated() {
            result[index].rank = rank + 1
            if rank < selectedPerEnd {
                result[index].role = "high-key"
            } else if rank >= eligible.count - selectedPerEnd {
                result[index].role = "low-key"
            }
        }
        return result
    }

    static func readStrata(_ url: URL) throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        guard let header = lines.first?.components(separatedBy: ","),
            let stemColumn = header.firstIndex(of: "stem"), let stratumColumn = header.firstIndex(of: "stratum")
        else { return [:] }
        var strata: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            let fields = line.components(separatedBy: ",")
            guard fields.count > max(stemColumn, stratumColumn) else { continue }
            strata[fields[stemColumn]] = fields[stratumColumn]
        }
        return strata
    }

    // MARK: Validation

    public struct ValidationRow: Sendable, Equatable {
        public let caseID: String
        public let quantity: String
        public let expected: String
        public let observed: String
        public let pass: Bool
    }

    static func validate(directory: URL, hashes: inout [String: String]) throws -> [ValidationRow] {
        var rows = FullColorValidation.syntheticRows()

        // Real pipeline: a solid white source.
        let white = directory.appendingPathComponent("solid-white.png")
        try writePNG(LinearImage(width: 660, height: 440, fill: SIMD3(1, 1, 1)), to: white)
        let whiteSource = try nativeSource(path: white.path)
        let whiteMask = try render(
            input: white.path, palette: "monochrome", background: maskGround, name: "solid-white-mask",
            directory: directory, hashes: &hashes)
        let whiteOnBlack = try render(
            input: white.path, palette: "fullColor", background: "#000000", name: "solid-white-fullcolor-black",
            directory: directory, hashes: &hashes)
        let whiteOnWhite = try render(
            input: white.path, palette: "fullColor", background: "#FFFFFF", name: "solid-white-fullcolor-white",
            directory: directory, hashes: &hashes)
        let whiteShape = try Fidelity.gridShape(whiteMask.grid)
        let whiteSourceLattice = Fidelity.CellLattice.source(
            width: whiteSource.width, height: whiteSource.height, columns: whiteShape.columns, rows: whiteShape.rows)
        let whiteLattice = try Fidelity.CellLattice.render(
            width: whiteMask.image.width, height: whiteMask.image.height, columns: whiteShape.columns,
            rows: whiteShape.rows, cellAspect: cellAspect)
        let maxDifference = zip(whiteOnBlack.image.pixels, whiteMask.image.pixels).reduce(Float(0)) {
            max($0, abs($1.0 - $1.1))
        }
        rows.append(
            .init(
                caseID: "real-white-on-black-equals-mask", quantity: "max linear pixel difference",
                expected: "0", observed: format(Double(maxDifference)), pass: maxDifference == 0))
        let onBlack = Fidelity.summarize(
            try Fidelity.measure(
                source: whiteSource, sourceLattice: whiteSourceLattice, render: whiteOnBlack.image,
                mask: whiteMask.image, renderLattice: whiteLattice, grid: whiteMask.grid))
        if let onBlack, let kept = onBlack.lightKept {
            rows.append(
                .init(
                    caseID: "real-white-on-black-equals-mask", quantity: "light kept minus mean coverage",
                    expected: "0 +/- 1e-9", observed: format(kept - onBlack.meanCoverage),
                    pass: abs(kept - onBlack.meanCoverage) <= 1e-9))
            rows.append(
                .init(
                    caseID: "real-white-on-black-equals-mask", quantity: "mean coverage",
                    expected: "> 0.05 (case is not vacuous)", observed: format(onBlack.meanCoverage),
                    pass: onBlack.meanCoverage > 0.05))
        } else {
            rows.append(
                .init(
                    caseID: "real-white-on-black-equals-mask", quantity: "light kept", expected: "defined",
                    observed: "NA", pass: false))
        }
        let onWhite = Fidelity.summarize(
            try Fidelity.measure(
                source: whiteSource, sourceLattice: whiteSourceLattice, render: whiteOnWhite.image,
                mask: whiteMask.image, renderLattice: whiteLattice, grid: whiteMask.grid))
        rows.append(
            .init(
                caseID: "real-white-on-white", quantity: "light kept", expected: "1 +/- 0.01",
                observed: format(onWhite?.lightKept), pass: abs((onWhite?.lightKept ?? 0) - 1) <= 0.01))
        rows.append(
            .init(
                caseID: "real-white-on-white", quantity: "mean channel error 0-255", expected: "<= 1",
                observed: format(onWhite?.meanChannelError255), pass: (onWhite?.meanChannelError255 ?? 99) <= 1))
        rows.append(
            .init(
                caseID: "real-white-on-white", quantity: "mean OKLab delta E", expected: "<= 0.005",
                observed: format(onWhite?.meanDeltaEOK), pass: (onWhite?.meanDeltaEOK ?? 99) <= 0.005))

        // Real pipeline: registration on vertical stripes, four cells black and
        // four white, so most black cells are uniform and render as spaces.
        let stripeCellWidth = 10
        var checker = LinearImage(width: columns * stripeCellWidth, height: 440, fill: .zero)
        for y in 0..<checker.height {
            for x in 0..<checker.width where (x / (4 * stripeCellWidth)) % 2 == 1 {
                checker.set(x: x, y: y, SIMD3(1, 1, 1))
            }
        }
        let checkerURL = directory.appendingPathComponent("stripes.png")
        try writePNG(checker, to: checkerURL)
        let checkerMask = try render(
            input: checkerURL.path, palette: "monochrome", background: maskGround, name: "stripes-mask",
            directory: directory, hashes: &hashes)
        let checkerShape = try Fidelity.gridShape(checkerMask.grid)
        let checkerLattice = try Fidelity.CellLattice.render(
            width: checkerMask.image.width, height: checkerMask.image.height, columns: checkerShape.columns,
            rows: checkerShape.rows, cellAspect: cellAspect)
        let spaces = checkerMask.grid.joined().filter { $0 == " " }.count
        rows.append(
            .init(
                caseID: "real-stripes-registration", quantity: "space cells", expected: ">= 50",
                observed: String(spaces), pass: spaces >= 50))
        let registered = Fidelity.blankCellInk(mask: checkerMask.image, lattice: checkerLattice, grid: checkerMask.grid)
        rows.append(
            .init(
                caseID: "real-stripes-registration", quantity: "mean coverage of space cells",
                expected: "<= 0.01", observed: format(registered), pass: (registered ?? 1) <= 0.01))
        var glyphInk = 0.0
        var glyphCells = 0
        for (row, characters) in checkerMask.grid.enumerated() {
            for (column, character) in characters.enumerated() where character != " " {
                glyphInk += Fidelity.luminance(checkerLattice.areaMean(checkerMask.image, row: row, column: column))
                glyphCells += 1
            }
        }
        let meanGlyphInk = glyphCells > 0 ? glyphInk / Double(glyphCells) : 0
        rows.append(
            .init(
                caseID: "real-stripes-registration", quantity: "mean coverage of glyph cells",
                expected: ">= 0.05", observed: format(meanGlyphInk), pass: meanGlyphInk >= 0.05))
        let shifted = Fidelity.blankCellInk(
            mask: checkerMask.image, lattice: checkerLattice.shifted(byCells: 0.5, 0), grid: checkerMask.grid)
        rows.append(
            .init(
                caseID: "known-wrong-half-cell-shift", quantity: "mean coverage of space cells",
                expected: "> 0.01 (flagged)", observed: format(shifted), pass: (shifted ?? 0) > 0.01))
        return rows
    }

    // MARK: Output

    static let summaryHeader = [
        "aski_git_sha", "image", "role", "ground", "band_kind", "band", "cells", "mean_source_luminance",
        "mean_rendered_luminance", "light_kept", "mean_channel_error_255", "mean_delta_e_ok", "p95_delta_e_ok",
        "mean_coverage", "contrast_cells", "mean_delta_l_ok", "p05_delta_l_ok", "median_delta_l_ok",
        "share_delta_l_ok_lt_0_10", "p05_wcag", "median_wcag", "share_wcag_lt_1_5", "blank_cell_ink",
    ]

    static func summaryRowsFor(
        cells: [Fidelity.CellMeasurement], gitSHA: String, image: String, role: String, ground: String,
        blankInk: Double?
    ) -> [[String]] {
        var groups: [(kind: String, band: String, cells: [Fidelity.CellMeasurement])] = [("all", "all", cells)]
        for band in Fidelity.SourceBand.allCases {
            groups.append(
                ("source", band.rawValue, cells.filter { Fidelity.SourceBand.of(sourceLuminance: $0.sourceLuminance) == band }))
        }
        for band in Fidelity.CoverageBand.allCases {
            groups.append(("coverage", band.rawValue, cells.filter { Fidelity.CoverageBand.of(coverage: $0.coverage) == band }))
        }
        return groups.map { group in
            let prefix = [gitSHA, image, role, ground, group.kind, group.band, String(group.cells.count)]
            let ink = group.kind == "all" ? format(blankInk) : "NA"
            guard let summary = Fidelity.summarize(group.cells) else {
                return prefix + Array(repeating: "NA", count: summaryHeader.count - prefix.count - 1) + [ink]
            }
            return prefix + [
                format(summary.meanSourceLuminance), format(summary.meanRenderedLuminance), format(summary.lightKept),
                format(summary.meanChannelError255), format(summary.meanDeltaEOK), format(summary.p95DeltaEOK),
                format(summary.meanCoverage), String(summary.contrastCells), format(summary.meanDeltaL),
                format(summary.p05DeltaL), format(summary.medianDeltaL), format(summary.shareDeltaLBelowCut),
                format(summary.p05WCAG), format(summary.medianWCAG), format(summary.shareWCAGBelowCut), ink,
            ]
        }
    }

    static func writeSelection(_ entries: [CorpusEntry], to url: URL) throws {
        let header = [
            "corpus", "stem", "path", "sha256", "color_model", "stratum", "width", "height",
            "mean_linear_luminance", "exclusion", "rank", "role",
        ]
        let rows = entries.map { entry in
            [
                entry.corpus, entry.stem, entry.relativePath, entry.sha256, entry.colorModel, entry.stratum,
                String(entry.width), String(entry.height), format(entry.meanLuminance), entry.exclusion ?? "",
                entry.rank.map(String.init) ?? "", entry.role ?? "",
            ]
        }
        try writeCSV(header: header, rows: rows, to: url)
    }

    static func writeValidation(_ rows: [ValidationRow], to url: URL) throws {
        try writeCSV(
            header: ["case", "quantity", "expected", "observed", "pass"],
            rows: rows.map { [$0.caseID, $0.quantity, $0.expected, $0.observed, $0.pass ? "true" : "false"] },
            to: url)
    }

    static func writeCells(_ cells: [Fidelity.CellMeasurement], to url: URL) throws {
        let header = [
            "row", "column", "character", "source_linear_rgb", "rendered_linear_rgb", "coverage",
            "glyph_linear_rgb", "ground_linear_rgb", "glyph_pixels", "ground_pixels", "source_luminance",
            "rendered_luminance", "channel_error_255", "delta_e_ok", "delta_l_ok", "wcag",
        ]
        let rows = cells.map { cell in
            [
                String(cell.row), String(cell.column),
                String(format: "U+%04X", cell.character.unicodeScalars.first?.value ?? 0),
                triple(cell.source), triple(cell.rendered), format(cell.coverage),
                cell.glyph.map(triple) ?? "NA", cell.ground.map(triple) ?? "NA", String(cell.glyphPixels),
                String(cell.groundPixels), format(cell.sourceLuminance), format(cell.renderedLuminance),
                format(cell.channelError255), format(cell.deltaEOK), format(cell.contrastDeltaL),
                format(cell.contrastWCAG),
            ]
        }
        try writeCSV(header: header, rows: rows, to: url)
    }

    static func writeCSV(header: [String], rows: [[String]], to url: URL) throws {
        let writer = try CSVWriter(url: url, columns: header)
        defer { try? writer.close() }
        for row in rows { try writer.writeRow(row) }
    }

    static func format(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "NA" }
        return String(format: "%.6f", value)
    }

    static func triple(_ value: SIMD3<Double>) -> String {
        "\(format(value.x));\(format(value.y));\(format(value.z))"
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Writes a linear image as an 8-bit sRGB PNG (validation sources only).
    static func writePNG(_ image: LinearImage, to url: URL) throws {
        var bytes = [UInt8](repeating: 255, count: image.width * image.height * 4)
        for index in 0..<(image.width * image.height) {
            for channel in 0..<3 {
                let encoded = Fidelity.srgbEncode(Double(image.pixels[index * 3 + channel]))
                bytes[index * 4 + channel] = UInt8((encoded * 255).rounded())
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let provider = CGDataProvider(data: Data(bytes) as CFData),
            let cgImage = CGImage(
                width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw Fidelity.InstrumentError.cannotDecode(url.lastPathComponent) }
        try DemoImageIO.writePNG(cgImage, to: url.path)
    }

    struct RunRecord: Encodable {
        struct Settings: Encodable {
            let columns: Int
            let width: Int
            let charset: String
            let algorithm: String
            let palette: String
            let grounds: [String]
            let maskPalette: String
            let maskGround: String
            let preserveAspect: Bool
            let composition: String
            let targetWidthResample: String
            let cellAspect: Double
        }
        struct Input: Encodable {
            let path: String
            let sha256: String
            let role: String
        }
        let command: String
        let askiGitSHA: String
        let operatingSystem: String
        let settings: Settings
        let inputs: [Input]
        let renderSHA256: [String: String]
    }
}

/// In-memory instrument cases with closed-form answers. Shared by the command
/// (which records them in validation.csv) and the unit tests.
public enum FullColorValidation {
    typealias Fidelity = FullColorFidelity

    /// One synthetic cell: source colour, glyph block size in pixels, glyph
    /// colour and ground colour, all linear.
    struct SyntheticCell {
        let source: SIMD3<Float>
        let glyphWidth: Int
        let glyphHeight: Int
        let glyph: SIMD3<Float>
        let ground: SIMD3<Float>
    }

    static let syntheticColumns = 4
    static let syntheticRowCount = 3
    static let syntheticCellWidth = 10
    static let syntheticCellHeight = 22
    static let syntheticAspect = 2.2
    static let sourceCellPixels = 2

    static func syntheticCells() -> [SyntheticCell] {
        let blocks = [(0, 0), (2, 3), (4, 6), (5, 11), (10, 4), (3, 22), (6, 6), (1, 1), (8, 15), (10, 22), (7, 9), (9, 2)]
        return (0..<(syntheticRowCount * syntheticColumns)).map { index in
            let row = index / syntheticColumns
            let column = index % syntheticColumns
            let source = SIMD3<Float>(Float(row + 1) / 4, Float(column + 1) / 5, 0.3)
            let glyph = SIMD3<Float>(min(1, source.x * 1.5), min(1, source.y * 1.5), 0.6)
            let ground = SIMD3<Float>(0.05, 0.02, Float(index) / 24)
            return SyntheticCell(
                source: source, glyphWidth: blocks[index].0, glyphHeight: blocks[index].1, glyph: glyph,
                ground: ground)
        }
    }

    /// Builds source, render and mask images and the glyph grid for the
    /// synthetic cells. A cell with a zero-area block is a space.
    static func syntheticImages(scale: Float = 1) -> (
        source: Fidelity.LinearImage, render: Fidelity.LinearImage, mask: Fidelity.LinearImage, grid: [[Character]]
    ) {
        let cells = syntheticCells()
        var source = Fidelity.LinearImage(
            width: syntheticColumns * sourceCellPixels, height: syntheticRowCount * sourceCellPixels, fill: .zero)
        var render = Fidelity.LinearImage(
            width: syntheticColumns * syntheticCellWidth, height: syntheticRowCount * syntheticCellHeight, fill: .zero)
        var mask = render
        var grid: [[Character]] = Array(repeating: [], count: syntheticRowCount)
        for (index, cell) in cells.enumerated() {
            let row = index / syntheticColumns
            let column = index % syntheticColumns
            for y in 0..<sourceCellPixels {
                for x in 0..<sourceCellPixels {
                    source.set(x: column * sourceCellPixels + x, y: row * sourceCellPixels + y, cell.source)
                }
            }
            for y in 0..<syntheticCellHeight {
                for x in 0..<syntheticCellWidth {
                    let inGlyph = x < cell.glyphWidth && y < cell.glyphHeight
                    let px = column * syntheticCellWidth + x
                    let py = row * syntheticCellHeight + y
                    render.set(x: px, y: py, (inGlyph ? cell.glyph : cell.ground) * scale)
                    mask.set(x: px, y: py, inGlyph ? SIMD3(1, 1, 1) : .zero)
                }
            }
            grid[row].append(cell.glyphWidth * cell.glyphHeight > 0 ? "#" : " ")
        }
        return (source, render, mask, grid)
    }

    static func syntheticLattices() throws -> (source: Fidelity.CellLattice, render: Fidelity.CellLattice) {
        (
            Fidelity.CellLattice.source(
                width: syntheticColumns * sourceCellPixels, height: syntheticRowCount * sourceCellPixels,
                columns: syntheticColumns, rows: syntheticRowCount),
            try Fidelity.CellLattice.render(
                width: syntheticColumns * syntheticCellWidth, height: syntheticRowCount * syntheticCellHeight,
                columns: syntheticColumns, rows: syntheticRowCount, cellAspect: syntheticAspect)
        )
    }

    static func maxAbsDifference(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>) -> Double {
        max(abs(lhs.x - rhs.x), abs(lhs.y - rhs.y), abs(lhs.z - rhs.z))
    }

    static func double(_ value: SIMD3<Float>) -> SIMD3<Double> {
        SIMD3(Double(value.x), Double(value.y), Double(value.z))
    }

    /// The closed-form rows: per-cell exactness of the two-colour case, image
    /// light kept, a darkened known-wrong render, and two refusals.
    public static func syntheticRows() -> [FullColorBaseline.ValidationRow] {
        var rows: [FullColorBaseline.ValidationRow] = []
        func add(_ caseID: String, _ quantity: String, _ expected: String, _ observed: Double?, _ pass: Bool) {
            rows.append(
                .init(
                    caseID: caseID, quantity: quantity, expected: expected,
                    observed: FullColorBaseline.format(observed), pass: pass))
        }
        do {
            let images = syntheticImages()
            let lattices = try syntheticLattices()
            let measured = try Fidelity.measure(
                source: images.source, sourceLattice: lattices.source, render: images.render, mask: images.mask,
                renderLattice: lattices.render, grid: images.grid)
            let area = Double(syntheticCellWidth * syntheticCellHeight)
            var worstMean = 0.0
            var worstCoverage = 0.0
            var worstContrast = 0.0
            var contrastPresenceOK = true
            var expectedSourceLight = 0.0
            var expectedRenderedLight = 0.0
            for (cell, observed) in zip(syntheticCells(), measured) {
                let k = Double(cell.glyphWidth * cell.glyphHeight) / area
                let expected = double(cell.glyph) * k + double(cell.ground) * (1 - k)
                worstMean = max(worstMean, maxAbsDifference(observed.rendered, expected))
                worstMean = max(worstMean, maxAbsDifference(observed.source, double(cell.source)))
                worstCoverage = max(worstCoverage, abs(observed.coverage - k))
                expectedSourceLight += Fidelity.luminance(double(cell.source))
                expectedRenderedLight += Fidelity.luminance(expected)
                // Contrast needs both glyph and ground pixels in the cell.
                if k > 0, k < 1 {
                    let deltaL = abs(Fidelity.oklab(double(cell.glyph)).x - Fidelity.oklab(double(cell.ground)).x)
                    worstContrast = max(worstContrast, abs((observed.contrastDeltaL ?? -1) - deltaL))
                } else if observed.contrastDeltaL != nil {
                    contrastPresenceOK = false
                }
            }
            add("synthetic-two-colour", "max cell mean error (linear)", "<= 1e-6", worstMean, worstMean <= 1e-6)
            add("synthetic-two-colour", "max coverage error", "<= 1e-9", worstCoverage, worstCoverage <= 1e-9)
            add(
                "synthetic-two-colour", "max glyph-ground delta L error", "<= 1e-6", worstContrast,
                worstContrast <= 1e-6 && contrastPresenceOK)
            let summary = Fidelity.summarize(measured)
            let expectedKept = expectedRenderedLight / expectedSourceLight
            add(
                "synthetic-two-colour", "light kept minus closed form", "0 +/- 1e-6",
                (summary?.lightKept ?? 0) - expectedKept, abs((summary?.lightKept ?? 0) - expectedKept) <= 1e-6)

            let dark = syntheticImages(scale: 0.5)
            let darkSummary = Fidelity.summarize(
                try Fidelity.measure(
                    source: dark.source, sourceLattice: lattices.source, render: dark.render, mask: dark.mask,
                    renderLattice: lattices.render, grid: dark.grid))
            let darkRatio = (darkSummary?.lightKept ?? 0) / (summary?.lightKept ?? 1)
            add(
                "known-wrong-darkened-render", "light kept ratio to undarkened", "0.5 +/- 1e-6 (flagged)", darkRatio,
                abs(darkRatio - 0.5) <= 1e-6)
            add(
                "known-wrong-darkened-render", "mean channel error increase", "> 0 (flagged)",
                (darkSummary?.meanChannelError255 ?? 0) - (summary?.meanChannelError255 ?? 0),
                (darkSummary?.meanChannelError255 ?? 0) > (summary?.meanChannelError255 ?? 0))

            var refusedGrid = false
            do {
                _ = try Fidelity.measure(
                    source: images.source, sourceLattice: lattices.source, render: images.render, mask: images.mask,
                    renderLattice: lattices.render, grid: Array(images.grid.dropLast()))
            } catch let error as Fidelity.InstrumentError {
                if case .textMismatch = error { refusedGrid = true }
            }
            add("known-wrong-grid-mismatch", "refused", "true", refusedGrid ? 1 : 0, refusedGrid)
            var refusedHeight = false
            do {
                _ = try Fidelity.CellLattice.render(
                    width: syntheticColumns * syntheticCellWidth, height: syntheticRowCount * syntheticCellHeight + 2,
                    columns: syntheticColumns, rows: syntheticRowCount, cellAspect: syntheticAspect)
            } catch let error as Fidelity.InstrumentError {
                if case .heightRule = error { refusedHeight = true }
            }
            add("known-wrong-height", "refused", "true", refusedHeight ? 1 : 0, refusedHeight)
        } catch {
            add("synthetic", "error", "no error \(String(describing: error).replacingOccurrences(of: ",", with: ";"))", nil, false)
        }
        return rows
    }
}
