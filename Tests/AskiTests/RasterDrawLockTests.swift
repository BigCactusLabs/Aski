import AskiToolSupport
import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import Aski

/// ASKI-112: concurrent renders must equal serial renders.
///
/// Core Graphics on macOS 27.2.1 corrupts pixels when several threads draw
/// antialiased or translucent content into separate bitmap contexts at once.
/// RasterDrawLock serialises every Aski raster loop that draws such content. Each
/// arm below renders one locked draw site on eight threads at once and compares every
/// output with a serial reference made first.
///
/// Rounds per arm come from the unlocked mismatch rate measured per render on eight
/// threads (ASKI-112 diagnosis note, "Fix" section). With a lock removed, the chance an
/// arm sees no mismatch is (1 - rate)^renders, below 1e-6 for every single-draw arm. The
/// rates and the bound describe this suite run alone on eight workers; when the gate runs
/// suites in parallel, fewer renders overlap and the bound is weaker.
@Suite struct RasterDrawLockTests {
    private static let threads = 8
    private static let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    private static let font = ASCIIFont.system(size: 10)

    /// A 24x12 grid; with a fallback, coverage steps through 0...1.
    private static func grid(
        characters: (Int, Int) -> Character,
        alpha: Float,
        fallback: MaskFallback? = nil,
        groundColor: CGColor? = nil
    ) -> ASCIIGrid {
        let cells = (0..<12).map { row in
            (0..<24).map { column in
                ASCIICell(
                    character: characters(row, column),
                    displayColor: SIMD3(Float(column) / 23, Float(row) / 11, 0.6),
                    alpha: alpha,
                    brightness: 0.5,
                    coverage: fallback == nil ? 1 : Float((row * 24 + column) % 7) / 6
                )
            }
        }
        return ASCIIGrid(cells: cells, colorSpace: .sRGB, maskFallback: fallback, maskGroundColor: groundColor)
    }

    private static func text(_ row: Int, _ column: Int) -> Character {
        Array("@#%&*+=-:.AaBbXx")[(row + column) % 16]
    }

    private static func braille(_ row: Int, _ column: Int) -> Character {
        Character(Unicode.Scalar(UInt32(0x2800 + (row * 24 + column) * 7 % 256))!)
    }

    private static let glyphs = grid(characters: text, alpha: 0.55)
    private static let brailleGlyphs = grid(characters: braille, alpha: 0.55)
    private static let characterFallback = grid(characters: { _, _ in " " }, alpha: 1, fallback: .character("#", color: nil))
    private static let maskGround = grid(
        characters: text,
        alpha: 0.55,
        fallback: .character("+", color: CGColor(red: 1, green: 1, blue: 0, alpha: 0.8)),
        groundColor: CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
    )
    private static let tiles = TileGridConverter().convert(
        TestImages.horizontalGradient(width: 240, height: 120),
        columns: 24,
        mask: MaskOptions(image: softMask, fallback: .solid(CGColor(red: 0, green: 0, blue: 1, alpha: 0.6)))
    )
    private static let softMask: CGImage = {
        let context = CGContext(
            data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 64,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        RasterDrawLock.withLock {
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
            context.setFillColor(gray: 1, alpha: 0.6)
            context.fillEllipse(in: CGRect(x: 4, y: 2, width: 56, height: 28))
        }
        return context.makeImage()!
    }()

    /// The MaskSnapshotTests.sameSourceCorpusGroundComparison "before" grid (corpus
    /// portrait, circle mask, original-image fallback), converted once.
    private static func snapshotSceneGrid() throws -> ASCIIGrid {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try DemoImageIO.loadImage(
            at: root.appending(path: "docs/Research/Corpus/nasa-occupancy-v1/assets/james-lovell-portrait.jpg").path)
        let context = CGContext(
            data: nil, width: 60, height: 80, bitsPerComponent: 8, bytesPerRow: 60,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: 10, y: 13, width: 40, height: 53))
        return DefaultConverter().convert(
            source, columns: 60, mask: MaskOptions(image: context.makeImage()!, fallback: .originalImage(source, sizing: .fill)))
    }

    private static func bytes(_ image: CGImage?) -> Data {
        image?.dataProvider?.data as Data? ?? Data()
    }

    private struct Arm: @unchecked Sendable {
        let name: String
        /// Measured unlocked mismatch rate per render, eight threads.
        let unlockedRate: Double
        let rounds: Int
        /// Even threads run the first draw, odd threads the last.
        let draws: [@Sendable () -> Data]
    }

    private final class Mismatches: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        func add(_ name: String) {
            lock.lock()
            counts[name, default: 0] += 1
            lock.unlock()
        }
        var snapshot: [String: Int] {
            lock.lock()
            defer { lock.unlock() }
            return counts
        }
    }

    @Test func concurrentRendersEqualSerialRenders() throws {
        let ciContext = CIContext(options: [.cacheIntermediates: false])
        let scene = try Self.snapshotSceneGrid()
        let sceneFont = ASCIIFont.courierPrime(size: 8)
        let glyphDraw: @Sendable () -> Data = {
            Self.bytes(Self.glyphs.renderImage(font: Self.font, backgroundColor: Self.black, scale: 2))
        }
        let brickDraw: @Sendable () -> Data = {
            Self.bytes(Self.tiles.renderImage(mode: .brick, cellShape: .square, scale: 12, backgroundColor: Self.black))
        }
        let arms: [Arm] = [
            // ImageRenderer glyph loop with BrailleRasterizer.draw, scale and target-width paths.
            Arm(name: "glyphs", unlockedRate: 0.98, rounds: 1, draws: [glyphDraw]),
            Arm(
                name: "braille", unlockedRate: 0.97, rounds: 1,
                draws: [
                    {
                        Self.bytes(Self.brailleGlyphs.renderImage(font: Self.font, backgroundColor: Self.black, scale: 2))
                    }
                ]),
            Arm(
                name: "target-width", unlockedRate: 0.99, rounds: 1,
                draws: [
                    {
                        Self.bytes(Self.glyphs.renderImage(font: Self.font, backgroundColor: Self.black, targetPixelWidth: 180))
                    }
                ]),
            // Mask-fallback overlay, and the mask-ground branch renderer.
            Arm(
                name: "fallback-overlay", unlockedRate: 0.96, rounds: 1,
                draws: [
                    {
                        Self.bytes(Self.characterFallback.renderImage(font: Self.font, backgroundColor: Self.black, scale: 2))
                    }
                ]),
            Arm(
                name: "mask-ground", unlockedRate: 0.97, rounds: 1,
                draws: [
                    {
                        Self.bytes(Self.maskGround.renderImage(font: Self.font, backgroundColor: Self.black, scale: 2))
                    }
                ]),
            // CellRasterBuilder (effects path): a translucent grid and the MaskSnapshotTests scene.
            Arm(
                name: "cell-raster", unlockedRate: 0.97, rounds: 1,
                draws: [
                    {
                        Self.bytes(CellRasterBuilder.makeASCIIRaster(grid: Self.glyphs, font: Self.font, scale: 2).image.cgImage)
                    }
                ]),
            Arm(
                name: "cell-raster-snapshot-scene", unlockedRate: 0.156, rounds: 11,
                draws: [
                    {
                        Self.bytes(CellRasterBuilder.makeASCIIRaster(grid: scene, font: sceneFont, scale: 1).image.cgImage)
                    }
                ]),
            // Tile renderer, tile raster for effects, tile coverage mask.
            Arm(name: "tiles", unlockedRate: 0.19, rounds: 9, draws: [brickDraw]),
            Arm(
                name: "tile-raster", unlockedRate: 0.16, rounds: 10,
                draws: [
                    {
                        Self.bytes(CellRasterBuilder.makeTileRaster(grid: Self.tiles, mode: .brick, cellShape: .square, scale: 12).image.cgImage)
                    }
                ]),
            Arm(
                name: "tile-coverage", unlockedRate: 0.23, rounds: 7,
                draws: [
                    {
                        let coverage = CoverageImageBuilder.makeTile(
                            grid: Self.tiles, mode: .brick, shape: .hex, scale: 12,
                            extent: CGRect(x: 0, y: 0, width: 300, height: 150), useHardEdges: true)
                        return Self.bytes(
                            ciContext.createCGImage(
                                coverage, from: coverage.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)))
                    }
                ]),
            // Cross-path: tile and glyph renders at once share the one lock.
            Arm(name: "mixed-tiles-glyphs", unlockedRate: 0.40, rounds: 4, draws: [brickDraw, glyphDraw]),
        ]

        let mismatches = Mismatches()
        for arm in arms {
            let references = arm.draws.map { draw in autoreleasepool { draw() } }
            #expect(references.allSatisfy { !$0.isEmpty }, "\(arm.name): empty serial reference")
            if arm.draws.count == 1 {
                #expect(pow(1 - arm.unlockedRate, Double(arm.rounds * Self.threads)) < 1e-6, "\(arm.name): too few renders")
            }
            for _ in 0..<arm.rounds {
                DispatchQueue.concurrentPerform(iterations: Self.threads) { thread in
                    autoreleasepool {
                        let index = thread % arm.draws.count
                        if arm.draws[index]() != references[index] {
                            mismatches.add(arm.name)
                        }
                    }
                }
            }
        }
        #expect(mismatches.snapshot.isEmpty, "concurrent renders differ from serial renders: \(mismatches.snapshot)")
    }
}
