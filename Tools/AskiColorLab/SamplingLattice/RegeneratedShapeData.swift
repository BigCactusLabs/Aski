import AskiToolSupport
import CoreText
import Foundation
import simd

@_spi(AskiResearch) import Aski

/// ASKI-78 AC#1: the built-in sets' loaded ShapeData channels, regenerated in
/// memory on the current host with the committed builder recipe, so the
/// selection-ceiling census can score committed bytes against what this OS
/// would produce without writing or committing a `.bin`.
///
/// The recipe mirrors `BuildStandardVectors.generateSingleCharsetBin` for the
/// three channels production loads (normalized brightness, raw density, the 60D
/// shape lanes) and for its ascending-brightness glyph order. The retired v3
/// structure block is not computed: `StandardCharacterSet.parse` reads and
/// discards it. `RegeneratedShapeDataTests` pins this mirror to the builder.
enum RegeneratedShapeData {
    /// Which ShapeData the census converter selects with.
    enum Source: String, CaseIterable, Sendable {
        /// The committed `Resources/ShapeData` bytes, through `StandardCharacterSet`.
        case committed
        /// The builder recipe re-run in memory on this host.
        case regenerated
    }

    /// A lab-only character set holding the four per-glyph arrays.
    struct GlyphSet: ASCIICharacterSet {
        let characters: [Character]
        let brightnessValues: [Float]
        let rawDensityValues: [Float]
        let shapeVectorLanes: [SIMD4<Float>]
    }

    /// The builder's input order per set (`BuildStandardVectors.allSets`). The
    /// sort below starts from this order, so ties resolve as the builder's do.
    static let specs: [(name: String, characters: [Character])] = [
        (
            "standard",
            Array(
                " !\"#$%&'()*+,-./0123456789:;<=>?@" + "ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`"
                    + "abcdefghijklmnopqrstuvwxyz{|}~")
        ),
        ("minimal", Array(" .:-=+*#%@")),
        ("blocks", Array(" ░▒▓█▄▀■")),
        ("dots", Array(" .·•∙◦○●")),
        ("lines", Array(" ─│┌┐└┘├┤┬┴┼")),
        ("diagonal", Array(" /\\X")),
        ("cross", Array(" +x*†")),
        ("diamond", Array(" ◇◈◆")),
        ("mixed", Array(" .·•/\\+x─│◇■")),
        ("braille", (0x2800...0x28FF).map { Character(UnicodeScalar($0)!) }),
    ]

    /// The builder's font: system Courier at 32 pt.
    static func builderFont() -> CTFont {
        CTFontCreateWithName("Courier" as CFString, 32, nil)
    }

    static func characterSet(named name: String) throws -> GlyphSet {
        guard let spec = specs.first(where: { $0.name == name }) else {
            throw SelectionCeilingError.unknownCharacterSet(name)
        }
        let lanesPerCharacter = StandardCharacterSet.lanesPerCharacter
        let brightness: [Float]
        let rawDensity: [Float]
        let lanes: [SIMD4<Float>]
        if name == "braille" {
            let rasterSize = 64
            var density: [Float] = []
            var packed: [SIMD4<Float>] = []
            for character in spec.characters {
                let pixels = BrailleRasterizer.rasterize(
                    codepoint: character.unicodeScalars.first!.value, size: rasterSize)
                density.append(pixels.reduce(0, +) / Float(pixels.count))
                let descriptor = ShapeContext.histogram60(pixels, width: rasterSize, height: rasterSize)
                for i in Swift.stride(from: 0, to: 60, by: 4) {
                    packed.append(
                        SIMD4<Float>(descriptor[i], descriptor[i + 1], descriptor[i + 2], descriptor[i + 3]))
                }
            }
            rawDensity = density
            let maxRaw = density.max() ?? 1
            brightness = maxRaw > 0 ? density.map { $0 / maxRaw } : density
            lanes = packed
        } else {
            let rasterized = RasterizedCharacterSet(characters: spec.characters, font: builderFont())
            brightness = rasterized.brightnessValues
            rawDensity = rasterized.rawDensityValues
            lanes = rasterized.shapeVectorLanes
        }
        let order = brightness.indices.sorted { brightness[$0] < brightness[$1] }
        return GlyphSet(
            characters: order.map { spec.characters[$0] },
            brightnessValues: order.map { brightness[$0] },
            rawDensityValues: order.map { rawDensity[$0] },
            shapeVectorLanes: order.flatMap { index in
                (0..<lanesPerCharacter).map { lanes[index * lanesPerCharacter + $0] }
            })
    }

    /// A copy of a committed set's arrays in the lab conformer, for the seam's
    /// identity check: it must select exactly as the committed set does.
    static func snapshot(_ characterSet: StandardCharacterSet) -> GlyphSet {
        GlyphSet(
            characters: characterSet.characters,
            brightnessValues: characterSet.brightnessValues,
            rawDensityValues: characterSet.rawDensityValues,
            shapeVectorLanes: characterSet.shapeVectorLanes)
    }

    // MARK: - Paired glyph-change census

    /// The conversion recipe a paired row compares under.
    enum Recipe: String, CaseIterable, Sendable {
        /// The selection-ceiling census converter (monochrome, sRGB, default
        /// options with the run's query polarity) at the run's columns and
        /// oversample.
        case census
        /// `FrozenRenderReference`'s conversion settings (76 columns, contrast
        /// 0.15, Display P3, `.wide`, oversample 2) with the set swapped.
        case frozenReference = "frozen-reference"
    }

    /// One fixture's count of cells whose rendered character differs between
    /// the committed and the regenerated set.
    struct PairedRow: Sendable, Equatable {
        let corpus: String
        let charset: String
        let recipe: Recipe
        let fixture: String
        let columns: Int
        let oversample: Int
        let rows: Int
        let gridColumns: Int
        let changedCells: Int
        let gitSHA: String

        var cells: Int { rows * gridColumns }
    }

    enum PairedError: Error, CustomStringConvertible {
        case gridShapeDiffers(charset: String, fixture: String)

        var description: String {
            switch self {
            case .gridShapeDiffers(let charset, let fixture):
                return
                    "committed and regenerated '\(charset)' grids differ in shape on \(fixture); the paired count needs identical cells"
            }
        }
    }

    static func changedCells(_ lhs: ASCIIGrid, _ rhs: ASCIIGrid) -> Int? {
        guard lhs.rows == rhs.rows, lhs.columns == rhs.columns else { return nil }
        var changed = 0
        for row in 0..<lhs.rows {
            for column in 0..<lhs.columns
            where lhs.cells[row][column].character != rhs.cells[row][column].character {
                changed += 1
            }
        }
        return changed
    }

    static func paired(
        columns: Int,
        oversamples: [Int],
        charsetNames: [String],
        corpus: String?,
        gitSHA: String,
        shapeQueryPolarity: ShapeQueryPolarity = .inverted
    ) throws -> [PairedRow] {
        let fixtures = try SteerableBattery.naturals(corpusDirectory: corpus)
        let corpusName = SelectionCeiling.corpusLabel(corpus)
        var options = RenderingOptions.default
        options.shapeQueryPolarity = shapeQueryPolarity
        var out: [PairedRow] = []
        for charsetName in charsetNames {
            let committed = try SelectionCeiling.characterSet(named: charsetName)
            let regenerated = try characterSet(named: charsetName)
            func record(
                _ recipe: Recipe, columns: Int, oversample: Int, fixture: ResidualFixture,
                _ lhs: ASCIIGrid, _ rhs: ASCIIGrid
            ) throws {
                guard let changed = changedCells(lhs, rhs) else {
                    throw PairedError.gridShapeDiffers(charset: charsetName, fixture: fixture.id)
                }
                out.append(
                    PairedRow(
                        corpus: corpusName, charset: charsetName, recipe: recipe,
                        fixture: fixture.id, columns: columns, oversample: oversample,
                        rows: lhs.rows, gridColumns: lhs.columns, changedCells: changed,
                        gitSHA: gitSHA))
            }
            for oversample in oversamples {
                let control = ASCIIConverter(
                    characterSet: committed, palette: BuiltInPalette.monochrome,
                    options: options, colorSpace: .sRGB, oversample: oversample)
                let treatment = ASCIIConverter(
                    characterSet: regenerated, palette: BuiltInPalette.monochrome,
                    options: options, colorSpace: .sRGB, oversample: oversample)
                for fixture in fixtures {
                    try record(
                        .census, columns: columns, oversample: oversample, fixture: fixture,
                        control.convert(fixture.image, columns: columns),
                        treatment.convert(fixture.image, columns: columns))
                }
            }
            let referenceOptions = RenderingOptions(brightness: 0, contrast: FrozenRenderReference.contrast)
            let referenceControl = ASCIIConverter(
                characterSet: committed, palette: FrozenRenderReference.Palette(),
                algorithm: .logPolar, tileShape: .wide, options: referenceOptions,
                colorSpace: FrozenRenderReference.colorSpace,
                oversample: FrozenRenderReference.oversample)
            let referenceTreatment = ASCIIConverter(
                characterSet: regenerated, palette: FrozenRenderReference.Palette(),
                algorithm: .logPolar, tileShape: .wide, options: referenceOptions,
                colorSpace: FrozenRenderReference.colorSpace,
                oversample: FrozenRenderReference.oversample)
            for fixture in fixtures {
                try record(
                    .frozenReference, columns: FrozenRenderReference.columns,
                    oversample: FrozenRenderReference.oversample, fixture: fixture,
                    referenceControl.convert(fixture.image, columns: FrozenRenderReference.columns),
                    referenceTreatment.convert(fixture.image, columns: FrozenRenderReference.columns))
            }
        }
        return out
    }

    static let pairedCSVHeader =
        "corpus,charset,recipe,fixture,columns,oversample,rows,gridColumns,cells,changedCells,changedShare,gitSHA"

    static func pairedCSV(_ rows: [PairedRow]) -> String {
        var lines = [pairedCSVHeader]
        for row in rows {
            let share = row.cells > 0 ? Double(row.changedCells) / Double(row.cells) : Double.nan
            lines.append(
                [
                    row.corpus, row.charset, row.recipe.rawValue, row.fixture,
                    String(row.columns), String(row.oversample), String(row.rows),
                    String(row.gridColumns), String(row.cells), String(row.changedCells),
                    SelectionCeiling.trimmed(share), row.gitSHA,
                ].map(SelectionCeiling.escaped).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    static func formatPaired(_ rows: [PairedRow]) -> String {
        var lines = ["# Committed vs regenerated ShapeData: changed cells"]
        lines.append("corpus | charset | recipe | fixture | cells | changed | share")
        for row in rows {
            lines.append(
                String(
                    format: "%@ | %@ | %@ | %@ | %d | %d | %.6f", row.corpus, row.charset,
                    row.recipe.rawValue, row.fixture, row.cells, row.changedCells,
                    row.cells > 0 ? Double(row.changedCells) / Double(row.cells) : Double.nan))
        }
        return lines.joined(separator: "\n")
    }
}
