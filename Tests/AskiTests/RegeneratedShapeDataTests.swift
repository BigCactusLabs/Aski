import AskiToolSupport
import CoreText
import Foundation
import Testing
import simd

@testable import Aski
@testable import AskiColorLab
@testable import BuildStandardVectors

/// ASKI-78 AC#1: the census treatment must be the committed builder recipe and
/// nothing else, and the lab seam it reaches the converter through must select
/// exactly as the committed path does.
@Suite struct RegeneratedShapeDataTests {
    @Test func specsMatchTheBuilderInputOrder() {
        #expect(RegeneratedShapeData.specs.map(\.name) == BuildStandardVectors.allSets.map(\.name))
        for (lab, builder) in zip(RegeneratedShapeData.specs, BuildStandardVectors.allSets) {
            #expect(lab.characters == builder.characters, "\(lab.name) characters differ from the builder")
        }
    }

    /// Bitwise: the lab's loaded channels and order equal what the builder would
    /// write to the .bin on this host, decoded by the audit's own reader.
    @Test(arguments: BuildStandardVectors.allSets.map(\.name))
    func regenerationEqualsTheBuilderLoadedChannels(_ name: String) throws {
        let spec = try #require(BuildStandardVectors.allSets.first { $0.name == name })
        let font = CTFontCreateWithName("Courier" as CFString, 32, nil)
        let built = try VectorBin.decode(BuildStandardVectors.generateSingleCharsetBin(spec: spec, font: font))
        let lab = try RegeneratedShapeData.characterSet(named: name)

        #expect(lab.characters.map { $0.unicodeScalars.first!.value } == built.glyphs.map(\.scalar))
        #expect(lab.brightnessValues.map(\.bitPattern) == built.glyphs.map(\.brightness.bitPattern))
        #expect(lab.rawDensityValues.map(\.bitPattern) == built.glyphs.map(\.rawDensity.bitPattern))
        let labShape = lab.shapeVectorLanes.flatMap { [$0.x, $0.y, $0.z, $0.w] }.map(\.bitPattern)
        #expect(labShape == built.glyphs.flatMap(\.shape).map(\.bitPattern))
    }

    /// The seam control: the lab conformer filled from committed bytes picks the
    /// same glyph as `StandardCharacterSet` in every cell, under both recipes the
    /// paired count uses.
    @Test func committedSnapshotSelectsLikeTheCommittedSet() throws {
        let fixture = try #require(try SteerableBattery.naturals().first)
        for (name, _) in RegeneratedShapeData.specs {
            let committed = try SelectionCeiling.characterSet(named: name)
            let snapshot = RegeneratedShapeData.snapshot(committed)
            let census = ASCIIConverter(characterSet: committed, palette: BuiltInPalette.monochrome)
            let censusSnapshot = ASCIIConverter(characterSet: snapshot, palette: BuiltInPalette.monochrome)
            let lhs = census.convert(fixture.image, columns: 76)
            let rhs = censusSnapshot.convert(fixture.image, columns: 76)
            #expect(lhs.rows > 0)
            #expect(RegeneratedShapeData.changedCells(lhs, rhs) == 0, "\(name) census recipe")

            let options = RenderingOptions(brightness: 0, contrast: FrozenRenderReference.contrast)
            let reference = ASCIIConverter(
                characterSet: committed, palette: FrozenRenderReference.Palette(), options: options,
                colorSpace: FrozenRenderReference.colorSpace, oversample: FrozenRenderReference.oversample)
            let referenceSnapshot = ASCIIConverter(
                characterSet: snapshot, palette: FrozenRenderReference.Palette(), options: options,
                colorSpace: FrozenRenderReference.colorSpace, oversample: FrozenRenderReference.oversample)
            #expect(
                RegeneratedShapeData.changedCells(
                    reference.convert(fixture.image, columns: FrozenRenderReference.columns),
                    referenceSnapshot.convert(fixture.image, columns: FrozenRenderReference.columns)) == 0,
                "\(name) frozen-reference recipe")
        }
    }

    @Test func changedCellsCountsCharacterDifferencesAndRejectsShapeMismatch() {
        func grid(_ rows: [String]) -> ASCIIGrid {
            ASCIIGrid(
                cells: rows.map { row in
                    row.map {
                        ASCIICell(
                            character: $0, displayColor: SIMD3<Float>(1, 1, 1), alpha: 1, brightness: 0)
                    }
                },
                colorSpace: .sRGB)
        }
        #expect(RegeneratedShapeData.changedCells(grid(["ab", "cd"]), grid(["ab", "cd"])) == 0)
        #expect(RegeneratedShapeData.changedCells(grid(["ab", "cd"]), grid(["xb", "cx"])) == 2)
        #expect(RegeneratedShapeData.changedCells(grid(["ab"]), grid(["ab", "cd"])) == nil)
    }

    @Test func pairedCSVCarriesCountsAndShare() {
        let row = RegeneratedShapeData.PairedRow(
            corpus: "nasa-steerable-v1", charset: "blocks", recipe: .frozenReference,
            fixture: "sahara-dunes", columns: 76, oversample: 2, rows: 10, gridColumns: 76,
            changedCells: 19, gitSHA: "abc1234")
        let lines = RegeneratedShapeData.pairedCSV([row]).split(separator: "\n").map(String.init)
        #expect(lines[0] == RegeneratedShapeData.pairedCSVHeader)
        #expect(lines[1] == "nasa-steerable-v1,blocks,frozen-reference,sahara-dunes,76,2,10,76,760,19,0.025,abc1234")
    }

    @Test func shapeDataOptionDefaultsToCommittedAndRejectsOtherValues() throws {
        #expect(try SelectionCeilingSubcommand.parse([]).shapeData == "committed")
        #expect(try SelectionCeilingSubcommand.parse(["--shape-data", "regenerated"]).shapeData == "regenerated")
        #expect(throws: (any Error).self) { _ = try SelectionCeilingSubcommand.parse(["--shape-data", "bogus"]) }
    }
}
