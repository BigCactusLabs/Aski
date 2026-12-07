// ASKI-112 concurrency harness (research only, not part of the gate).
// Copy into Tests/AskiTests/ for a run, then remove it. See README.md in this directory.
import AskiToolSupport
import CoreGraphics
import CoreImage
import CoreText
import Darwin
import Foundation
import ImageIO
import Testing
@testable import Aski

/// Pixel-exact comparison of renders made on several threads at once against a
/// serial reference made first in the same process. Runs only when ASKI112_ARM and
/// ASKI112_OUT are set.
@Suite struct ASKI112ConcurrencyTests {
    static let env = ProcessInfo.processInfo.environment
    static let arm = env["ASKI112_ARM"] ?? ""
    static let outDir = env["ASKI112_OUT"]
    static let rounds = min(Int(env["ASKI112_ROUNDS"] ?? "") ?? 200, 5000)
    static let threads = max(2, min(Int(env["ASKI112_THREADS"] ?? "") ?? 8, 16))
    static let footprintLimit: UInt64 = 8 << 30

    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: Inputs (the sameSourceCorpusGroundComparison "before" render)

    struct Scene: @unchecked Sendable {
        let source: CGImage
        let grid: ASCIIGrid
        let font: ASCIIFont
    }

    static func makeScene() throws -> Scene {
        let source = try DemoImageIO.loadImage(
            at: root.appending(path: "docs/Research/Corpus/nasa-occupancy-v1/assets/james-lovell-portrait.jpg").path)
        let mask = circleMask(width: 60, height: 80)
        let grid = DefaultConverter().convert(
            source,
            columns: 60,
            mask: MaskOptions(image: mask, fallback: .originalImage(source, sizing: .fill), groundColor: nil)
        )
        return Scene(source: source, grid: grid, font: .courierPrime(size: 8))
    }

    /// The test's own call (MaskSnapshotTests.renderSameSourceMask, groundColor nil).
    static func renderFull(_ scene: Scene) -> CGImage {
        scene.grid.renderImage(
            font: scene.font,
            backgroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            scale: 1,
            composition: CompositionOptions(background: .original(scene.source, sizing: .fill))
        )
    }

    /// Stage 1 alone: the production cell raster (Core Graphics + Core Text).
    static func renderRaster(_ scene: Scene) -> CGImage {
        CellRasterBuilder.makeASCIIRaster(grid: scene.grid, font: scene.font, scale: 1, coverageMode: .multiplyCoverage)
            .image.cgImage!
    }

    /// Stage 2 alone: the production Core Image graph and shared context, fed a fixed
    /// cell raster made serially.
    static func renderCI(_ scene: Scene, raster: CGImage) -> CGImage {
        let cellRaster = CellRaster(image: CIImage(cgImage: raster), pixelWidth: raster.width, pixelHeight: raster.height)
        let extent = EffectsRenderEngine.outputExtent(for: cellRaster)
        let mask = EffectsRenderEngine.makeASCIIMaskInput(grid: scene.grid, font: scene.font, scale: 1, extent: extent)
        let final = EffectsRenderEngine.computeFinalCIImage(
            cellRaster: cellRaster,
            colorSpace: scene.grid.colorSpace,
            composition: CompositionOptions(background: .original(scene.source, sizing: .fill)),
            lighting: nil,
            effects: .init(),
            mask: mask
        )
        return EffectsRenderEngine.shared.context.createCGImage(
            final, from: extent, format: .RGBA8, colorSpace: EffectsRenderEngine.renderColorSpaceCG(scene.grid.colorSpace))!
    }

    /// A copy of CellRasterBuilder.makeASCIIRaster's drawing loop with the H1 controls:
    /// one process-wide lock around each glyph draw, antialiasing off, or a 16-bit context.
    static let drawLock = NSLock()
    static func renderReplica(_ scene: Scene, lock: Bool, antialias: Bool, sixteenBit: Bool) -> CGImage {
        let grid = scene.grid
        let glyphWidth = scene.font.pointSize * 0.6
        let glyphHeight = scene.font.pointSize * 1.2
        let width = Int(ceil(CGFloat(grid.columns) * glyphWidth))
        let height = Int(ceil(CGFloat(grid.rows) * glyphHeight))
        let bits = sixteenBit ? 16 : 8
        let info =
            sixteenBit
            ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            : CGImageAlphaInfo.premultipliedLast.rawValue
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: width * 4 * bits / 8,
            space: grid.composition.cgColorSpace(for: grid.colorSpace), bitmapInfo: info)!
        context.setShouldAntialias(antialias)
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.textMatrix = .identity
        var lineCache = CellLineCache(font: scene.font)
        let baselineOffset = CTFontGetDescent(scene.font.ctFont)
        for (rowIndex, row) in grid.cells.enumerated() {
            let y = CGFloat(grid.rows - rowIndex - 1) * glyphHeight + baselineOffset
            for (columnIndex, cell) in row.enumerated() {
                let alpha = max(0, min(1, cell.alpha * cell.coverage))
                guard alpha > 0 else { continue }
                let line = lineCache.line(for: cell.character)
                context.setFillColor(grid.colorSpace.encodedColor(cell.displayColor, alpha: alpha))
                context.textPosition = CGPoint(x: CGFloat(columnIndex) * glyphWidth, y: y)
                if lock {
                    drawLock.lock()
                    CTLineDraw(line, context)
                    drawLock.unlock()
                } else {
                    CTLineDraw(line, context)
                }
            }
        }
        return context.makeImage()!
    }

    /// The pattern DTS described in forum thread 851778, independent of Aski:
    /// antialiased translucent ellipses and text whose color and alpha change between
    /// fills, in an 8-bit RGBA context.
    static func renderSynthetic(seed: UInt64, lock: Bool, opaque: Bool = false) -> CGImage {
        let size = 256
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.clear(CGRect(x: 0, y: 0, width: size, height: size))
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        func next() -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state % 10_000) / 10_000
        }
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "Aski 112", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ]))
        for i in 0..<400 {
            let color = CGColor(srgbRed: next(), green: next(), blue: next(), alpha: opaque ? 1 : 0.1 + 0.8 * next())
            let rect = CGRect(x: next() * 230, y: next() * 230, width: 4 + next() * 40, height: 4 + next() * 40)
            if lock { drawLock.lock() }
            context.setFillColor(color)
            if i % 2 == 0 {
                context.fillEllipse(in: rect)
            } else {
                context.textPosition = rect.origin
                CTLineDraw(line, context)
            }
            if lock { drawLock.unlock() }
        }
        return context.makeImage()!
    }

    /// The snapshot library's comparison redraw (swift-snapshot-testing NSImage.swift,
    /// context(for:)): the image drawn into a new 8-bit premultipliedLast context.
    static func snapshotRedraw(_ image: CGImage) -> [UInt8] {
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent,
            bytesPerRow: image.bytesPerRow, space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let count = context.bytesPerRow * context.height
        return [UInt8](UnsafeRawBufferPointer(start: context.data!, count: count))
    }

    /// Work other suites do during the core phase: plain 8-bit text renders.
    static let stressGrid = DefaultConverter().convert(TestImages.horizontalGradient(width: 240, height: 120), columns: 32)
    static func renderStress() -> CGImage {
        stressGrid.renderImage(font: .system(size: 10), backgroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1), scale: 1)
    }

    /// Translucent glyphs, as in MaskSnapshotTests.hardMaskVsSoftMask: soft circle mask,
    /// so edge cells draw with alpha * coverage below 1.
    static let translucentGrid = DefaultConverter().convert(
        TestImages.horizontalGradient(width: 240, height: 120),
        columns: 32,
        mask: MaskOptions(
            image: circleMask(width: 64, height: 32), fallback: .solid(CGColor(red: 0, green: 0, blue: 1, alpha: 1)), softEdges: true)
    )
    static func renderTranslucentStress() -> CGImage {
        translucentGrid.renderImage(font: .system(size: 10), backgroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1), scale: 1)
    }
    static let serialLock = NSLock()

    // MARK: Utilities

    static func circleMask(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: width / 6, y: height / 6, width: width * 2 / 3, height: height * 2 / 3))
        return context.makeImage()!
    }

    static func bytes(_ image: CGImage) -> [UInt8] {
        [UInt8](image.dataProvider!.data! as Data)
    }

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }

    /// Differing pixels as "x,y ch=c ref->got" (top-left origin, 4 bytes per pixel
    /// for 8-bit images, 8 for 16-bit), first 8 listed.
    static func describe(_ ref: [UInt8], _ got: [UInt8], rowBytes: Int, bytesPerPixel: Int) -> String {
        guard ref.count == got.count else { return "size \(ref.count) vs \(got.count)" }
        var n = 0
        var maxDiff = 0
        var pixels = Set<Int>()
        var listed: [String] = []
        for i in 0..<ref.count where ref[i] != got[i] {
            n += 1
            maxDiff = max(maxDiff, abs(Int(ref[i]) - Int(got[i])))
            let y = i / rowBytes
            let x = (i % rowBytes) / bytesPerPixel
            pixels.insert(y * 100_000 + x)
            if listed.count < 8 { listed.append("(\(x),\(y)) b\(i % bytesPerPixel) \(ref[i])->\(got[i])") }
        }
        return "\(n) bytes, \(pixels.count) pixels, max \(maxDiff): " + listed.joined(separator: " ")
    }

    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        private var counts: [String: (runs: Int, mismatches: Int)] = [:]
        private var detailBudget: [String: Int] = [:]
        private var histogram: [String: [String: Int]] = [:]
        private var singles: [String] = []
        let path: String

        init(path: String) { self.path = path }

        func emit(_ line: String) {
            lock.lock()
            lines.append(line)
            try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            lock.unlock()
        }

        func record(_ stage: String, _ ref: [UInt8], _ got: [UInt8], rowBytes: Int, bytesPerPixel: Int = 4, context: String) {
            let equal = ref == got
            lock.lock()
            var c = counts[stage] ?? (0, 0)
            c.runs += 1
            if !equal { c.mismatches += 1 }
            counts[stage] = c
            let budget = detailBudget[stage] ?? 20
            let report = !equal && budget > 0
            if report { detailBudget[stage] = budget - 1 }
            lock.unlock()
            if !equal {
                // Size class of the difference: pixels and largest channel delta.
                var pixels = Set<Int>()
                var maxDiff = 0
                if ref.count == got.count {
                    for i in 0..<ref.count where ref[i] != got[i] {
                        pixels.insert(i / bytesPerPixel)
                        maxDiff = max(maxDiff, abs(Int(ref[i]) - Int(got[i])))
                    }
                }
                func bucket(_ v: Int, _ edges: [Int]) -> String {
                    for (j, e) in edges.enumerated() where v <= e { return j == 0 ? "\(e)" : "\(edges[j - 1] + 1)-\(e)" }
                    return ">\(edges.last!)"
                }
                let key = "px " + bucket(pixels.count, [1, 4, 16, 64]) + " / max " + bucket(maxDiff, [1, 3, 15, 63])
                lock.lock()
                histogram[stage, default: [:]][key, default: 0] += 1
                if pixels.count == 1, singles.count < 40 {
                    let p = pixels.first!
                    let x = (p * bytesPerPixel % rowBytes) / bytesPerPixel
                    let y = p * bytesPerPixel / rowBytes
                    singles.append("\(stage) (\(x),\(y)) max \(maxDiff) \(context)")
                }
                lock.unlock()
            }
            if report {
                emit("MISMATCH \(stage) \(context): " + ASKI112ConcurrencyTests.describe(ref, got, rowBytes: rowBytes, bytesPerPixel: bytesPerPixel))
            }
        }

        func histogramReport() -> String {
            lock.lock()
            defer { lock.unlock() }
            let h = histogram.keys.sorted().map { stage in
                "\(stage): " + histogram[stage]!.keys.sorted().map { "[\($0)] \(histogram[stage]![$0]!)" }.joined(separator: ", ")
            }
            return (h + ["single-pixel differences (first 40): " + (singles.isEmpty ? "none" : singles.joined(separator: "; "))])
                .joined(separator: "\n")
        }

        func summary() -> String {
            lock.lock()
            defer { lock.unlock() }
            return counts.keys.sorted().map { "\($0): \(counts[$0]!.mismatches)/\(counts[$0]!.runs) differ" }.joined(separator: "; ")
        }
    }

    // MARK: Arms

    @Test(.enabled(if: outDir != nil && !arm.isEmpty)) func concurrency() throws {
        let recorder = Recorder(path: Self.outDir! + "/arm-\(Self.arm).txt")
        let scene = try Self.makeScene()
        recorder.emit("arm=\(Self.arm) rounds=\(Self.rounds) threads=\(Self.threads) grid=\(scene.grid.columns)x\(scene.grid.rows)")

        // Serial references, made before any concurrent work.
        let fullRef = autoreleasepool { Self.renderFull(scene) }
        let rasterRef = autoreleasepool { Self.renderRaster(scene) }
        let fullBytes = Self.bytes(fullRef)
        let rasterBytes = Self.bytes(rasterRef)
        let ciBytes = autoreleasepool { Self.bytes(Self.renderCI(scene, raster: rasterRef)) }
        let redrawBytes = Self.snapshotRedraw(fullRef)
        let stressBytes = autoreleasepool { Self.bytes(Self.renderStress()) }
        let translucentBytes = autoreleasepool { Self.bytes(Self.renderTranslucentStress()) }
        recorder.emit("full \(fullRef.width)x\(fullRef.height) rowBytes \(fullRef.bytesPerRow); raster rowBytes \(rasterRef.bytesPerRow)")
        recorder.emit("serial check: CI stage on serial raster equals full render: \(ciBytes == fullBytes); redraw equals render bytes: \(redrawBytes == fullBytes)")

        // Golden check: the committed PNG through the snapshot library's redraw.
        let goldenPath = Self.root.appending(
            path: "Tests/AskiTests/__Snapshots__/MaskSnapshotTests/sameSourceCorpusGroundComparison.docc-mask-ground-before.png")
        if let src = CGImageSourceCreateWithURL(goldenPath as CFURL, nil), let golden = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let g = Self.snapshotRedraw(golden)
            recorder.emit("golden vs serial render (snapshot redraw): " + (g == redrawBytes ? "equal" : Self.describe(g, redrawBytes, rowBytes: fullRef.bytesPerRow, bytesPerPixel: 4)))
            let pixel = (141 * fullRef.bytesPerRow) + 197 * 4
            let rasterPixel = (141 * rasterRef.bytesPerRow) + 197 * 4
            recorder.emit("pixel (197,141): golden \(Array(g[pixel..<pixel + 4])) render \(Array(redrawBytes[pixel..<pixel + 4])) cell raster \(Array(rasterBytes[rasterPixel..<rasterPixel + 4]))")
        }

        // Replica and synthetic references, also serial.
        let replicaModes: [(String, Bool, Bool, Bool)] = [
            ("replica-8bit", false, true, false), ("replica-8bit-lock", true, true, false),
            ("replica-8bit-noaa", false, false, false), ("replica-16bit", false, true, true),
        ]
        var replicaRefs: [String: [UInt8]] = [:]
        for (name, lock, aa, sixteen) in replicaModes {
            replicaRefs[name] = autoreleasepool { Self.bytes(Self.renderReplica(scene, lock: lock, antialias: aa, sixteenBit: sixteen)) }
        }
        recorder.emit("serial check: replica-8bit equals production cell raster: \(replicaRefs["replica-8bit"]! == rasterBytes)")
        let syntheticRefs: [[UInt8]] = (0..<UInt64(Self.threads)).map { seed in
            autoreleasepool { Self.bytes(Self.renderSynthetic(seed: seed, lock: false)) }
        }
        let opaqueRefs: [[UInt8]] = (0..<UInt64(Self.threads)).map { seed in
            autoreleasepool { Self.bytes(Self.renderSynthetic(seed: seed, lock: false, opaque: true)) }
        }
        let refBox = UnsafeSendable(value: (replicaRefs, syntheticRefs))

        let threads = Self.threads
        let started = Date()
        var peak: UInt64 = 0
        for round in 0..<Self.rounds {
            DispatchQueue.concurrentPerform(iterations: threads) { k in
                autoreleasepool {
                    let ctx = "round \(round) thread \(k)"
                    let (replicaRefs, syntheticRefs) = refBox.value
                    switch Self.arm {
                    case "serial":
                        // Same work as "full", one thread at a time.
                        Self.drawLock.lock()
                        let full = Self.renderFull(scene)
                        Self.drawLock.unlock()
                        recorder.record("full", fullBytes, Self.bytes(full), rowBytes: full.bytesPerRow, context: ctx)
                    case "full":
                        // Every thread renders the snapshot scene through the public call.
                        let full = Self.renderFull(scene)
                        recorder.record("full", fullBytes, Self.bytes(full), rowBytes: full.bytesPerRow, context: ctx)
                    case "stress":
                        // Thread 0 renders the snapshot scene; the others render what other suites draw.
                        if k == 0 {
                            let full = Self.renderFull(scene)
                            recorder.record("full", fullBytes, Self.bytes(full), rowBytes: full.bytesPerRow, context: ctx)
                        } else {
                            let s = Self.renderStress()
                            recorder.record("stress", stressBytes, Self.bytes(s), rowBytes: s.bytesPerRow, context: ctx)
                        }
                    case "stages":
                        // Each stage alone, all threads in the same stage per round.
                        switch round % 3 {
                        case 0:
                            let r = Self.renderRaster(scene)
                            recorder.record("raster", rasterBytes, Self.bytes(r), rowBytes: r.bytesPerRow, context: ctx)
                        case 1:
                            let c = Self.renderCI(scene, raster: rasterRef)
                            recorder.record("ci", ciBytes, Self.bytes(c), rowBytes: c.bytesPerRow, context: ctx)
                        default:
                            recorder.record("redraw", redrawBytes, Self.snapshotRedraw(fullRef), rowBytes: fullRef.bytesPerRow, context: ctx)
                        }
                    case "replica":
                        let (name, lock, aa, sixteen) = replicaModes[round % replicaModes.count]
                        let r = Self.renderReplica(scene, lock: lock, antialias: aa, sixteenBit: sixteen)
                        recorder.record(
                            name, replicaRefs[name]!, Self.bytes(r), rowBytes: r.bytesPerRow, bytesPerPixel: sixteen ? 8 : 4, context: ctx)
                    case "stress-translucent":
                        // Thread 0 renders the snapshot scene; the others draw translucent glyphs.
                        if k == 0 {
                            let full = Self.renderFull(scene)
                            recorder.record("full", fullBytes, Self.bytes(full), rowBytes: full.bytesPerRow, context: ctx)
                        } else {
                            let s = Self.renderTranslucentStress()
                            recorder.record("translucent", translucentBytes, Self.bytes(s), rowBytes: s.bytesPerRow, context: ctx)
                        }
                    case "replica-serial":
                        // Control: the replica modes with each whole render serialized.
                        let (name, lock, aa, sixteen) = replicaModes[round % replicaModes.count]
                        Self.serialLock.lock()
                        let r = Self.renderReplica(scene, lock: lock, antialias: aa, sixteenBit: sixteen)
                        Self.serialLock.unlock()
                        recorder.record(
                            name, replicaRefs[name]!, Self.bytes(r), rowBytes: r.bytesPerRow, bytesPerPixel: sixteen ? 8 : 4, context: ctx)
                    case "synthetic-opaque":
                        let s = Self.renderSynthetic(seed: UInt64(k), lock: false, opaque: true)
                        recorder.record("synthetic-opaque", opaqueRefs[k], Self.bytes(s), rowBytes: s.bytesPerRow, context: ctx)
                    case "synthetic":
                        let lock = round % 2 == 1
                        let s = Self.renderSynthetic(seed: UInt64(k), lock: lock)
                        recorder.record(lock ? "synthetic-lock" : "synthetic", syntheticRefs[k], Self.bytes(s), rowBytes: s.bytesPerRow, context: ctx)
                    default:
                        break
                    }
                }
            }
            let fp = Self.footprint()
            peak = max(peak, fp)
            if fp > Self.footprintLimit {
                recorder.emit("ABORT: footprint \(fp >> 20) MB at round \(round)")
                Issue.record("footprint guard")
                return
            }
            if round % 500 == 0 { recorder.emit("round \(round): footprint \(fp >> 20) MB; \(recorder.summary())") }
        }
        recorder.emit(String(format: "done in %.1f s, peak footprint %llu MB", Date().timeIntervalSince(started), peak >> 20))
        recorder.emit("SUMMARY \(Self.arm): \(recorder.summary())")
        recorder.emit("HISTOGRAM\n" + recorder.histogramReport())
    }
}

/// Carries serial references into the concurrent closures; they are only read there.
struct UnsafeSendable<T>: @unchecked Sendable {
    let value: T
}
