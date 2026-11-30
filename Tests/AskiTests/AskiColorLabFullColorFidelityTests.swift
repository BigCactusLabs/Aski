import Foundation
import Testing

@testable import AskiColorLab

/// ASKI-107 AC#1 instrument arithmetic: colour conversions, fractional cell
/// averaging, render-lattice geometry, banding, corpus selection and the
/// closed-form validation cases the lab command records.
@Suite struct AskiColorLabFullColorFidelityTests {
    typealias Fidelity = FullColorFidelity

    @Test func srgbTransferHitsKnownPointsAndRoundTrips() {
        #expect(Fidelity.srgbDecode(0) == 0)
        #expect(abs(Fidelity.srgbDecode(1) - 1) < 1e-12)
        #expect(abs(Fidelity.srgbDecode(0.5) - 0.214041) < 1e-6)
        // The standard's two breakpoints (0.04045 encoded, 0.0031308 linear)
        // do not quite meet, so the round trip is exact only to about 1e-7.
        for value in [0.0, 0.02, 0.04045, 0.2, 0.5, 0.9, 1.0] {
            #expect(abs(Fidelity.srgbEncode(Fidelity.srgbDecode(value)) - value) < 1e-6)
        }
        #expect(Fidelity.srgbEncode(1.5) == Fidelity.srgbEncode(1))
        #expect(Fidelity.srgbEncode(-0.5) == 0)
    }

    @Test func oklabAndContrastMatchReferenceValues() {
        let white = Fidelity.oklab(SIMD3(1, 1, 1))
        #expect(abs(white.x - 1) < 1e-4)
        #expect(abs(white.y) < 1e-4)
        #expect(abs(white.z) < 1e-4)
        #expect(Fidelity.oklab(SIMD3(0, 0, 0)) == SIMD3(0, 0, 0))
        // Ottosson's published sRGB red: L 0.627955, a 0.224863, b 0.125846.
        let red = Fidelity.oklab(SIMD3(1, 0, 0))
        #expect(abs(red.x - 0.627955) < 1e-4)
        #expect(abs(red.y - 0.224863) < 1e-4)
        #expect(abs(red.z - 0.125846) < 1e-4)
        #expect(abs(Fidelity.wcagRatio(1, 0) - 21) < 1e-12)
        #expect(Fidelity.wcagRatio(0.3, 0.3) == 1)
        #expect(abs(Fidelity.luminance(SIMD3(1, 1, 1)) - 1) < 1e-12)
        #expect(abs(Fidelity.channelError255(SIMD3(1, 1, 1), SIMD3(0, 0, 0)) - 255) < 1e-9)
        #expect(Fidelity.deltaEOK(SIMD3(0.2, 0.4, 0.6), SIMD3(0.2, 0.4, 0.6)) == 0)
    }

    @Test func percentileInterpolatesLinearly() {
        #expect(Fidelity.percentile([4, 1, 3, 2], 0.5) == 2.5)
        #expect(abs((Fidelity.percentile([1, 2, 3, 4], 0.95) ?? 0) - 3.85) < 1e-12)
        #expect(Fidelity.percentile([7], 0.95) == 7)
        #expect(Fidelity.percentile([], 0.5) == nil)
    }

    @Test func areaMeanSplitsPixelsAtFractionalEdges() {
        let image = Fidelity.LinearImage(width: 3, height: 1, pixels: [0, 0, 0, 1, 1, 1, 0, 0, 0])
        let lattice = Fidelity.CellLattice.source(width: 3, height: 1, columns: 2, rows: 1)
        // Cell 0 covers [0, 1.5): one pixel of 0 and half a pixel of 1.
        #expect(abs(lattice.areaMean(image, row: 0, column: 0).x - 1.0 / 3.0) < 1e-12)
        #expect(abs(lattice.areaMean(image, row: 0, column: 1).x - 1.0 / 3.0) < 1e-12)
        #expect(lattice.cell(containingPixelX: 1, y: 0)?.column == 1)
        #expect(lattice.cell(containingPixelX: 0, y: 0)?.column == 0)
    }

    @Test func renderLatticeFollowsTheExactWidthHeightRule() throws {
        let columns = 132
        let width = 1760
        let aspect = 2.2
        for rows in [1, 3, 45, 61] {
            let cellHeight = Double(width) / Double(columns) * aspect
            let height = Int((cellHeight * Double(rows)).rounded(.up))
            let lattice = try Fidelity.CellLattice.render(
                width: width, height: height, columns: columns, rows: rows, cellAspect: aspect)
            #expect(abs(lattice.originY - (Double(height) - cellHeight * Double(rows))) < 1e-9)
            #expect(lattice.originY >= 0 && lattice.originY < 1)
            #expect(lattice.cell(containingPixelX: width - 1, y: height - 1)?.row == rows - 1)
            #expect(lattice.cell(containingPixelX: width - 1, y: height - 1)?.column == columns - 1)
            #expect(throws: Fidelity.InstrumentError.self) {
                try Fidelity.CellLattice.render(
                    width: width, height: height + 1, columns: columns, rows: rows, cellAspect: aspect)
            }
        }
    }

    @Test func bandsUseEncodedSourceLuminanceAndMaskCoverage() {
        #expect(Fidelity.SourceBand.of(sourceLuminance: Fidelity.srgbDecode(29.0 / 255)) == .dark)
        #expect(Fidelity.SourceBand.of(sourceLuminance: Fidelity.srgbDecode(30.0 / 255)) == .mid)
        #expect(Fidelity.SourceBand.of(sourceLuminance: Fidelity.srgbDecode(220.0 / 255)) == .mid)
        #expect(Fidelity.SourceBand.of(sourceLuminance: Fidelity.srgbDecode(221.0 / 255)) == .light)
        #expect(Fidelity.CoverageBand.of(coverage: 0) == .trace)
        #expect(Fidelity.CoverageBand.of(coverage: 0.02) == .sparse)
        #expect(Fidelity.CoverageBand.of(coverage: 0.1) == .light)
        #expect(Fidelity.CoverageBand.of(coverage: 0.25) == .medium)
        #expect(Fidelity.CoverageBand.of(coverage: 0.3) == .dense)
    }

    @Test func syntheticValidationCasesAllPass() {
        let rows = FullColorValidation.syntheticRows()
        #expect(rows.count == 8)
        for row in rows {
            #expect(row.pass, "\(row.caseID) \(row.quantity): observed \(row.observed)")
        }
    }

    @Test func blankCellInkSeparatesRegisteredFromShiftedLattice() throws {
        let images = FullColorValidation.syntheticImages()
        let lattices = try FullColorValidation.syntheticLattices()
        let registered = try #require(
            Fidelity.blankCellInk(mask: images.mask, lattice: lattices.render, grid: images.grid))
        #expect(registered == 0)
        let shifted = try #require(
            Fidelity.blankCellInk(mask: images.mask, lattice: lattices.render.shifted(byCells: 0.5, 0), grid: images.grid))
        #expect(shifted > 0.01)
    }

    @Test func selectionRanksEligibleImagesAndMarksBothEnds() {
        func entry(_ stem: String, _ luminance: Double, _ exclusion: String? = nil) -> FullColorBaseline.CorpusEntry {
            FullColorBaseline.CorpusEntry(
                corpus: "c", stem: stem, relativePath: "c/assets/\(stem).jpg", sha256: stem, colorModel: "rgb",
                stratum: "s", width: 1, height: 1, meanLuminance: luminance, exclusion: exclusion, rank: nil, role: nil)
        }
        let selected = FullColorBaseline.applySelection([
            entry("a", 0.5), entry("b", 0.9), entry("c", 0.95, "stratum line-art"), entry("d", 0.1),
            entry("e", 0.3), entry("f", 0.01), entry("g", 0.7),
        ])
        let roles = Dictionary(uniqueKeysWithValues: selected.map { ($0.stem, $0.role ?? "") })
        #expect(roles == ["a": "", "b": "high-key", "c": "", "d": "low-key", "e": "", "f": "low-key", "g": "high-key"])
        #expect(selected.first { $0.stem == "c" }?.rank == nil)
        #expect(selected.first { $0.stem == "b" }?.rank == 1)
        #expect(selected.first { $0.stem == "f" }?.rank == 6)
    }

    @Test func parseGridDropsOnlyTheTrailingEmptyLine() {
        #expect(FullColorBaseline.parseGrid("ab\n c\n") == [["a", "b"], [" ", "c"]])
        #expect(FullColorBaseline.parseGrid("ab\n c") == [["a", "b"], [" ", "c"]])
    }
}
