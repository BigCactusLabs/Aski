import CoreGraphics
import CoreImage
import Dispatch
import Foundation
import Testing
import os

@testable import Aski

/// ASKI-117 stress probe: concurrent renders through the one shared `CIContext`
/// (`EffectsRenderEngine.shared`), each compared byte for byte with a serial
/// reference so silent corruption counts as a failure as well as a crash.
///
/// Opt-in: set `ASKI117_STRESS_ROUNDS` (1...10000) to the rounds each worker runs.
/// Arms run one at a time (`.serialized`) so a failure names its path:
/// - `ciOnly`: CIImages built serially, then only `createCGImage` runs concurrently.
/// - `syncPaths`: the synchronous public render paths that end in the shared context.
/// - `asyncEngine`: one `AskiRenderEngine` per worker, rendering concurrently.
/// - `coreGraphicsOnly`: control with no Core Image in the path (plain glyph renderer).
/// Each arm first runs the same rounds on one worker (serial control), then concurrently.
/// Worker 0 of `syncPaths` and `asyncEngine` also calls `clearCaches()` (`flushCaches`)
/// every 16th round.
@Suite(.serialized) struct SharedCIContextStressTests {
    private static let roundsVariable = "ASKI117_STRESS_ROUNDS"
    private static let workers = max(2, ProcessInfo.processInfo.activeProcessorCount)
    private static let font = ASCIIFont.system(size: 12)
    private static let background = CGColor(red: 0.05, green: 0.04, blue: 0.08, alpha: 1)
    private static let effects = EffectChain([
        .vignette(intensity: 0.5), .filmGrain(intensity: 0.5, seed: 7), .scanLines(intensity: 1, frequency: 4),
    ])

    private static func rounds() throws -> Int {
        let raw = try #require(ProcessInfo.processInfo.environment[roundsVariable])
        let rounds = try #require(Int(raw), "\(roundsVariable) must be an integer")
        try #require((1...10_000).contains(rounds), "\(roundsVariable) must be in 1...10000")
        return rounds
    }

    private static let characters: [Character] = Array("@#%*+=-:. ")

    private static func asciiGrid(ground: CGColor? = nil) -> ASCIIGrid {
        let cells = (0..<24).map { row in
            (0..<40).map { column -> ASCIICell in
                let index = row * 40 + column
                return ASCIICell(
                    character: characters[index % characters.count],
                    displayColor: SIMD3(Float(index % 7) / 6, Float((index * 3) % 11) / 10, Float((index * 5) % 13) / 12),
                    alpha: [1, 0.7, 0.4][index % 3],
                    brightness: 0.5,
                    coverage: [1, 0.6, 0.2][(index / 3) % 3]
                )
            }
        }
        return ASCIIGrid(
            cells: cells, colorSpace: .sRGB,
            maskFallback: ground == nil ? nil : .solid(CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)),
            maskGroundColor: ground)
    }

    private static func tileGrid(ground: CGColor? = nil) -> TileGrid {
        let cells = (0..<32).map { row in
            (0..<48).map { column -> TileCell in
                let index = row * 48 + column
                return TileCell(
                    displayColor: SIMD3(Float(index % 9) / 8, Float((index * 7) % 5) / 4, Float((index * 2) % 17) / 16),
                    alpha: [1, 0.8][index % 2],
                    brightness: 0.5,
                    coverage: [1, 0.5, 0.25][(index / 2) % 3]
                )
            }
        }
        return TileGrid(
            cells: cells, colorSpace: .sRGB,
            maskFallback: ground == nil ? nil : .solid(CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1)),
            maskGroundColor: ground)
    }

    private struct Fingerprint: Equatable {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let bytes: Data?

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            bytesPerRow = image.bytesPerRow
            bytes = image.dataProvider?.data as Data?
        }

        /// 0 when identical; otherwise the largest byte difference (255 for a shape change).
        func maxDelta(from other: Fingerprint) -> Int {
            guard self != other else { return 0 }
            guard width == other.width, height == other.height, bytesPerRow == other.bytesPerRow,
                let lhs = bytes, let rhs = other.bytes, lhs.count == rhs.count
            else { return 255 }
            return zip(lhs, rhs).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
        }
    }

    private struct Case: Sendable {
        let name: String
        let render: @Sendable () -> CGImage?
    }

    private final class Tally: Sendable {
        private let state = OSAllocatedUnfairLock(
            initialState: (renders: 0, mismatches: [String: Int](), maxDelta: [String: Int](), flushes: 0))

        func record(_ name: String, _ actual: Fingerprint?, _ reference: Fingerprint) {
            let delta = actual.map { $0.maxDelta(from: reference) } ?? 255
            state.withLock { tally in
                tally.renders += 1
                guard delta > 0 else { return }
                tally.mismatches[name, default: 0] += 1
                tally.maxDelta[name] = max(tally.maxDelta[name] ?? 0, delta)
            }
        }

        func flushed() { state.withLock { $0.flushes += 1 } }

        var snapshot: (renders: Int, mismatches: [String: Int], maxDelta: [String: Int], flushes: Int) {
            state.withLock { $0 }
        }

        func report(_ arm: String, phase: String, workers: Int, rounds: Int, cases: Int, since start: Date) {
            let result = snapshot
            print(
                "ASKI-117 arm=\(arm) phase=\(phase) workers=\(workers) rounds=\(rounds) cases=\(cases)"
                    + " renders=\(result.renders) flushes=\(result.flushes) mismatches=\(result.mismatches)"
                    + " maxChannelDelta=\(result.maxDelta) seconds=\(Date().timeIntervalSince(start))")
        }
    }

    /// Renders every case once for the reference, then runs the cases `rounds` times on
    /// one thread (the serial control) and from `workers` threads at once; each
    /// concurrent worker starts at a different case so the paths overlap.
    private static func stress(arm: String, cases: [Case], flushing: Bool, drawsWithCoreGraphics: Bool) throws {
        let rounds = try rounds()
        let references = try cases.map { item in
            try autoreleasepool { Fingerprint(try #require(item.render(), "\(item.name) reference")) }
        }
        try #require(references.allSatisfy { $0.bytes != nil && $0.width > 1 && $0.height > 1 })
        for (phase, workers) in [("serial", 1), ("concurrent", Self.workers)] {
            let tally = Tally()
            let start = Date()
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                for round in 0..<rounds {
                    if flushing, worker == 0, round % 16 == 15 {
                        EffectsRenderEngine.shared.context.clearCaches()
                        tally.flushed()
                    }
                    for offset in cases.indices {
                        let index = (worker + offset) % cases.count
                        autoreleasepool {
                            tally.record(cases[index].name, cases[index].render().map(Fingerprint.init), references[index])
                        }
                    }
                }
            }
            tally.report(arm, phase: phase, workers: workers, rounds: rounds, cases: cases.count, since: start)
            #expect(tally.snapshot.renders == workers * rounds * cases.count)
            expectNoMismatches(
                tally.snapshot.mismatches, arm: arm, phase: phase,
                knownIssue: drawsWithCoreGraphics && phase == "concurrent")
        }
    }

    /// Known issue (ASKI-112, Apple forum thread 851778): Core Graphics drawing into
    /// separate 8-bit bitmap contexts on several threads at once corrupts output on
    /// macOS 26 and 27, so the concurrent phase of an arm that draws glyph or mask
    /// rasters with Core Graphics differs from the serial reference. Only that
    /// expectation is a known issue; it is intermittent so an OS without the defect
    /// passes. Remove this wrapper when ASKI-112 lands a fix.
    private static func expectNoMismatches(_ mismatches: [String: Int], arm: String, phase: String, knownIssue: Bool) {
        guard knownIssue else {
            #expect(mismatches.isEmpty, "\(arm) \(phase)")
            return
        }
        withKnownIssue("ASKI-112: concurrent Core Graphics raster corruption", isIntermittent: true) {
            #expect(mismatches.isEmpty, "\(arm) \(phase)")
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment[SharedCIContextStressTests.roundsVariable] != nil))
    func ciOnly() throws {
        let ascii = Self.asciiGrid()
        let tiles = Self.tileGrid()
        let images: [(String, CIImage, CGColorSpace)] = [
            (
                "asciiEffectsCI",
                ascii.renderCIImage(font: Self.font, backgroundColor: Self.background, scale: 2, effects: Self.effects),
                EffectsRenderEngine.renderColorSpaceCG(ascii.colorSpace)
            ),
            (
                "tileEffectsCI",
                tiles.renderCIImage(scale: 12, backgroundColor: Self.background, effects: Self.effects),
                EffectsRenderEngine.renderColorSpaceCG(tiles.colorSpace)
            ),
        ]
        let cases = try images.map { name, image, space in
            let extent = image.extent
            try #require(!extent.isInfinite && !extent.isEmpty, "\(name) extent \(extent)")
            // Same call shape as the production render tails (ASCIIGrid+Effects.swift, TileGrid+Effects.swift).
            return Case(name: name) {
                EffectsRenderEngine.shared.context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: space)
            }
        }
        try Self.stress(arm: "ciOnly", cases: cases, flushing: false, drawsWithCoreGraphics: false)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment[SharedCIContextStressTests.roundsVariable] != nil))
    func syncPaths() throws {
        let ascii = Self.asciiGrid()
        let tiles = Self.tileGrid()
        let ground = CGColor(red: 0.2, green: 0.02, blue: 0.02, alpha: 0.8)
        let maskedASCII = Self.asciiGrid(ground: ground)
        let maskedTiles = Self.tileGrid(ground: ground)
        let font = Self.font
        let background = Self.background
        let effects = Self.effects
        let cases = [
            Case(name: "asciiEffects") {
                ascii.renderImage(font: font, backgroundColor: background, scale: 2, effects: effects)
            },
            Case(name: "tileEffects") {
                tiles.renderImage(scale: 12, backgroundColor: background, effects: effects)
            },
            Case(name: "asciiMaskGround") {
                maskedASCII.renderImage(font: font, backgroundColor: background, scale: 2)
            },
            Case(name: "tileMaskGround") {
                maskedTiles.renderImage(mode: .mosaic, scale: 12, backgroundColor: background)
            },
        ]
        try Self.stress(arm: "syncPaths", cases: cases, flushing: true, drawsWithCoreGraphics: true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment[SharedCIContextStressTests.roundsVariable] != nil))
    func asyncEngine() async throws {
        let rounds = try Self.rounds()
        let ascii = Self.asciiGrid()
        let tiles = Self.tileGrid()
        let font = Self.font
        let background = Self.background
        let effects = Self.effects
        let reference = AskiRenderEngine()
        let asciiReference = Fingerprint(
            try await reference.render(ascii, font: font, backgroundColor: background, scale: 2, effects: effects))
        let tileReference = Fingerprint(
            try await reference.render(tiles, scale: 12, backgroundColor: background, effects: effects))
        for (phase, workers) in [("serial", 1), ("concurrent", Self.workers)] {
            let tally = Tally()
            let start = Date()
            try await withThrowingTaskGroup(of: Void.self) { group in
                for worker in 0..<workers {
                    group.addTask {
                        let engine = AskiRenderEngine()
                        for round in 0..<rounds {
                            if worker == 0, round % 16 == 15 {
                                await engine.flushCaches()
                                tally.flushed()
                            }
                            // The engine wraps each createCGImage in an autoreleasepool.
                            let first = try await engine.render(
                                ascii, font: font, backgroundColor: background, scale: 2, effects: effects)
                            autoreleasepool { tally.record("engineASCII", Fingerprint(first), asciiReference) }
                            let second = try await engine.render(
                                tiles, scale: 12, backgroundColor: background, effects: effects)
                            autoreleasepool { tally.record("engineTile", Fingerprint(second), tileReference) }
                        }
                    }
                }
                try await group.waitForAll()
            }
            tally.report("asyncEngine", phase: phase, workers: workers, rounds: rounds, cases: 2, since: start)
            #expect(tally.snapshot.renders == workers * rounds * 2)
            Self.expectNoMismatches(
                tally.snapshot.mismatches, arm: "asyncEngine", phase: phase, knownIssue: phase == "concurrent")
        }
    }

    /// Attribution control with no Core Image in the path: the plain glyph renderer
    /// draws only through Core Graphics bitmap contexts.
    @Test(.enabled(if: ProcessInfo.processInfo.environment[SharedCIContextStressTests.roundsVariable] != nil))
    func coreGraphicsOnly() throws {
        let ascii = Self.asciiGrid()
        let font = Self.font
        let background = Self.background
        try Self.stress(
            arm: "coreGraphicsOnly",
            cases: [Case(name: "asciiPlain") { ascii.renderImage(font: font, backgroundColor: background, scale: 2) }],
            flushing: false, drawsWithCoreGraphics: true)
    }
}
