import Foundation
import Testing

@testable import AskiColorLab

/// ASKI-107 AC#3 instrument: the fit-specific validation cases the lab records
/// before any corpus image is measured. Synthetic inputs only.
@Suite struct AskiColorLabFullColorFitTests {
    @Test func fitValidationPassesCorrectCasesAndFlagsKnownWrongOnes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("aski-107-fit-validation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rows = try FullColorFit.validateFit(directory: directory)
        #expect(rows.count == 5)
        for row in rows {
            #expect(row.pass, "\(row.caseID) \(row.quantity) observed \(row.observed)")
        }
    }

    @Test func gatesFollowTheFrozenThresholds() {
        var gates = FullColorFit.Gates(
            lightKept: 1.0, meanChannelError255: 4, meanDeltaEOK: 0.02, p95DeltaEOK: 0.05, nonBlankCells: 10,
            floorViolations: 0, fidelityPixels: 100, fidelityViolations: 0)
        #expect(gates.pass)
        gates.lightKept = 0.969
        #expect(!gates.lightPass)
        gates.lightKept = 1.031
        #expect(!gates.lightPass)
        gates.lightKept = 0.97
        gates.meanChannelError255 = 4.01
        #expect(!gates.channelPass)
        gates.meanChannelError255 = 1
        gates.p95DeltaEOK = 0.051
        #expect(!gates.deltaEPass)
        gates.p95DeltaEOK = 0.01
        gates.floorViolations = 1
        #expect(!gates.floorPass)
        gates.floorViolations = 0
        gates.fidelityViolations = 1
        #expect(!gates.fidelityPass && !gates.pass)
    }
}
