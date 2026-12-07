// ASKI-112 per-site concurrency harness (research only, not part of the gate).
// Copy into Tests/AskiTests/ for a run, then remove it. See README.md in this directory.
import CoreGraphics
import CoreImage
import CoreText
import Darwin
import Foundation
import ImageIO
import Testing
@_spi(AskiResearch) @testable import Aski

/// Each round, every thread runs the same draw site; each output is byte-compared with a
/// serial reference made first in the same process. Runs only when ASKI112_SITES and
/// ASKI112_OUT are set. ASKI112_SITES is a comma-separated list of site names, or "all".
@Suite struct ASKI112SitesTests {
    static let env = ProcessInfo.processInfo.environment
    static let sites = env["ASKI112_SITES"] ?? ""
    static let outDir = env["ASKI112_OUT"]
    static let rounds = min(Int(env["ASKI112_ROUNDS"] ?? "") ?? 200, 5000)
    static let threads = max(2, min(Int(env["ASKI112_THREADS"] ?? "") ?? 8, 16))
    static let footprintLimit: UInt64 = 8 << 30

    // MARK: Inputs

    static let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let font = ASCIIFont.system(size: 10)

    /// A 24x12 grid with a coverage ramp; characters chosen per site.
    static func grid(character: (Int, Int) -> Character, alpha: Float, fallback: MaskFallback?) -> ASCIIGrid {
        let cells = (0..<12).map { row in
            (0..<24).map { column in
                ASCIICell(
                    character: character(row, column),
                    displayColor: SIMD3(Float(column) / 23, Float(row) / 11, 0.6),
                    alpha: alpha,
                    brightness: 0.5,
                    coverage: fallback == nil ? 1 : Float((row * 24 + column) % 7) / 6
                )
            }
        }
        return ASCIIGrid(cells: cells, colorSpace: .sRGB, maskFallback: fallback)
    }

    /// A translucent RGBA image: soft-edged disc over transparent.
    static let translucentImage: CGImage = {
        let size = 97
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for step in 0..<12 {
            let inset = CGFloat(step) * 4
            context.setFillColor(CGColor(red: 1, green: CGFloat(step) / 12, blue: 0.2, alpha: 0.15))
            context.fillEllipse(in: CGRect(x: inset, y: inset, width: CGFloat(size) - 2 * inset, height: CGFloat(size) - 2 * inset))
        }
        return context.makeImage()!
    }()

    /// The translucent image round-tripped through PNG so ImageIO backs it (utType != nil).
    static let imageIOTranslucentImage: CGImage = {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, translucentImage, nil)
        CGImageDestinationFinalize(destination)
        let source = CGImageSourceCreateWithData(data, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, nil)!
    }()

    static let softMask: CGImage = {
        let context = CGContext(
            data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 64,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        context.setFillColor(gray: 1, alpha: 0.6)
        context.fillEllipse(in: CGRect(x: 4, y: 2, width: 56, height: 28))
        return context.makeImage()!
    }()

    static let gradient: CGImage = {
        let width = 240, height = 120
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for x in 0..<width {
            context.setFillColor(CGColor(red: CGFloat(x) / CGFloat(width), green: 0.4, blue: 1 - CGFloat(x) / CGFloat(width), alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        return context.makeImage()!
    }()

    static let overlaySolid = grid(character: { _, _ in " " }, alpha: 1, fallback: .solid(CGColor(red: 0.2, green: 0.5, blue: 1, alpha: 0.7)))
    static let overlayImage = grid(character: { _, _ in " " }, alpha: 1, fallback: .originalImage(gradient, sizing: .fill))
    static let overlayCharacter = grid(character: { _, _ in " " }, alpha: 1, fallback: .character("#", color: nil))
    static let brailleOpaque = grid(character: { r, c in Character(Unicode.Scalar(UInt32(0x2800 + (r * 24 + c) * 7 % 256))!) }, alpha: 1, fallback: nil)
    static let brailleTranslucent = grid(character: { r, c in Character(Unicode.Scalar(UInt32(0x2800 + (r * 24 + c) * 7 % 256))!) }, alpha: 0.55, fallback: nil)
    static let glyphTranslucent = grid(character: { r, c in Array("@#%&*+=-:.AaBbXx")[(r + c) % 16] }, alpha: 0.55, fallback: nil)
    static let tileGrid = TileGridConverter().convert(
        gradient, columns: 24, mask: MaskOptions(image: softMask, fallback: .solid(CGColor(red: 0, green: 0, blue: 1, alpha: 0.6)), softEdges: true))

    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func cgBytes(_ image: CGImage) -> [UInt8] {
        let data = image.dataProvider!.data! as Data
        return [UInt8](data)
    }

    static func floatBytes(_ values: [Float]) -> [UInt8] {
        values.withUnsafeBytes { [UInt8]($0) }
    }

    /// The site table: name -> one draw, returned as bytes.
    static let table: [(String, @Sendable () -> [UInt8])] = [
        ("overlay-solid", { cgBytes(overlaySolid.renderImage(font: font, backgroundColor: black, scale: 2)) }),
        ("overlay-image", { cgBytes(overlayImage.renderImage(font: font, backgroundColor: black, scale: 2)) }),
        ("overlay-character", { cgBytes(overlayCharacter.renderImage(font: font, backgroundColor: black, scale: 2)) }),
        ("braille-draw", { cgBytes(brailleOpaque.renderImage(font: font, backgroundColor: black, scale: 2)) }),
        ("braille-draw-translucent", { cgBytes(brailleTranslucent.renderImage(font: font, backgroundColor: black, scale: 2)) }),
        ("braille-rasterize", {
            floatBytes((0..<16).flatMap { BrailleRasterizer.rasterize(codepoint: UInt32(0x2800 + $0 * 17), size: 48) })
        }),
        ("charset", {
            let set = RasterizedCharacterSet(characters: Array("@#%&*+=-:. AaBbXx"), font: CTFontCreateWithName("Menlo" as CFString, 24, nil))
            return floatBytes(set.brightnessValues + set.shapeVectorLanes.flatMap { [$0.x, $0.y, $0.z, $0.w] })
        }),
        ("tile-pixelart", { cgBytes(tileGrid.renderImage(mode: .pixelArt, cellShape: .square, scale: 6, backgroundColor: black)) }),
        ("tile-brick", { cgBytes(tileGrid.renderImage(mode: .brick, cellShape: .square, scale: 12, backgroundColor: black)) }),
        ("tile-raster", {
            let raster = CellRasterBuilder.makeTileRaster(grid: tileGrid, mode: .brick, cellShape: .square, scale: 12)
            return cgBytes(ciContext.createCGImage(raster.image, from: raster.image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))!)
        }),
        ("coverage-tile", {
            let image = CoverageImageBuilder.makeTile(
                grid: tileGrid, mode: .brick, shape: .hex, scale: 12, extent: CGRect(x: 0, y: 0, width: 300, height: 150), useHardEdges: true)
            return cgBytes(ciContext.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))!)
        }),
        ("read-rgba8", { readRGBA8(translucentImage, width: 61, height: 43, targetColorSpace: .sRGB) ?? [] }),
        ("mask-sample", { floatBytes(MaskSampler.sample(MaskOptions(image: translucentImage, softEdges: true), columns: 41, rows: 23) ?? []) }),
        ("owned-bitmap", { cgBytes(OwnedBitmapImage.materialize(imageIOTranslucentImage)) }),
        ("encoder-draw", {
            // Replica of ASCIIVideoEncoder.makePixelBuffer's drawing (private there): BGRA
            // premultipliedFirst, opaque black fill, then the frame image drawn on top.
            let width = 98, height = 98
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.setFillColor(black)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(translucentImage, in: CGRect(x: 0, y: 1, width: 97, height: 97))
            return cgBytes(context.makeImage()!)
        }),
        ("glyph-translucent", { cgBytes(glyphTranslucent.renderImage(font: font, backgroundColor: black, scale: 2)) }),
        ("target-width", { cgBytes(glyphTranslucent.renderImage(font: font, backgroundColor: black, targetPixelWidth: 180)) }),
        ("extended-range", {
            cgBytes(
                glyphOpaque.renderExtendedRangeImage(
                    font: font, backgroundColor: black, scale: 2, emission: EmissionOptions(k: 1, threshold: 0.5, maxHeadroom: 4))!)
        }),
        ("mask-ground", { cgBytes(glyphGround.renderImage(font: font, backgroundColor: black, scale: 2)) }),
        ("ascii-raster", {
            let raster = CellRasterBuilder.makeASCIIRaster(grid: glyphTranslucent, font: font, scale: 2)
            return cgBytes(ciContext.createCGImage(raster.image, from: raster.image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))!)
        }),
        ("snapshot-scene", { cgBytes(snapshotScene(groundColor: nil)) }),
        // Test-helper drawing outside Aski's lock (Tests/AskiTests survey).
        ("helper-ellipse", {
            // MaskSnapshotTests.circleMask: gray context, antialiased opaque ellipse.
            let context = CGContext(
                data: nil, width: 60, height: 80, bitsPerComponent: 8, bytesPerRow: 60,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
            context.setFillColor(gray: 1, alpha: 1)
            context.fillEllipse(in: CGRect(x: 10, y: 13.3, width: 40, height: 53.3))
            return cgBytes(context.makeImage()!)
        }),
        ("helper-ctline", {
            // RenderConcurrencyTests.drawReferenceCells: translucent attributed CTLines.
            let context = CGContext(
                data: nil, width: 240, height: 144, bitsPerComponent: 8, bytesPerRow: 240 * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.textMatrix = .identity
            for row in 0..<12 {
                for column in 0..<24 {
                    let attributed = NSAttributedString(
                        string: String(Array("@#%&*+=-:.AaBbXx")[(row + column) % 16]),
                        attributes: [
                            NSAttributedString.Key(kCTFontAttributeName as String): font.ctFont,
                            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                                CGColor(red: CGFloat(column) / 23, green: CGFloat(row) / 11, blue: 0.6, alpha: 0.55),
                        ])
                    context.textPosition = CGPoint(x: CGFloat(column) * 10, y: CGFloat(row) * 12 + 2)
                    CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
                }
            }
            return cgBytes(context.makeImage()!)
        }),
        ("helper-gradient-stroke", {
            // TargetSizePreparationTests-style scene: gradient, ellipses, stroked path.
            let w: CGFloat = 160, h: CGFloat = 120
            let context = CGContext(
                data: nil, width: 160, height: 120, bitsPerComponent: 8, bytesPerRow: 160 * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                colors: [CGColor(red: 0.1, green: 0.2, blue: 0.6, alpha: 1), CGColor(red: 0.9, green: 0.6, blue: 0.2, alpha: 1)] as CFArray,
                locations: [0, 1])!
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.7))
            context.fillEllipse(in: CGRect(x: w * 0.12, y: h * 0.18, width: w * 0.3, height: h * 0.45))
            context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.8))
            context.setLineWidth(3)
            context.move(to: CGPoint(x: 5, y: 5))
            context.addLine(to: CGPoint(x: w - 7, y: h - 11))
            context.strokePath()
            return cgBytes(context.makeImage()!)
        }),
        ("snapshot-scene-ground", { cgBytes(snapshotScene(groundColor: CGColor(srgbRed: 8 / 255, green: 8 / 255, blue: 8 / 255, alpha: 1))) }),
    ]

    static let glyphOpaque = grid(character: { r, c in Array("@#%&*+=-:.AaBbXx")[(r + c) % 16] }, alpha: 1, fallback: nil)
    static let glyphGround = ASCIIGrid(
        cells: glyphTranslucent.cells.enumerated().map { r, row in
            row.enumerated().map { c, cell in
                ASCIICell(
                    character: cell.character, displayColor: cell.displayColor, alpha: cell.alpha, brightness: cell.brightness,
                    coverage: Float((r * 24 + c) % 5) / 4)
            }
        },
        colorSpace: .sRGB,
        maskFallback: .character("+", color: CGColor(red: 1, green: 1, blue: 0, alpha: 0.8)),
        maskGroundColor: CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
    )

    /// MaskSnapshotTests.renderSameSourceMask on the corpus portrait.
    static let portrait: CGImage = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/Research/Corpus/nasa-occupancy-v1/assets/james-lovell-portrait.jpg")
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, nil)!
    }()
    static let portraitMask: CGImage = {
        let context = CGContext(
            data: nil, width: 60, height: 80, bitsPerComponent: 8, bytesPerRow: 60,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: 6, y: 8, width: 48, height: 64))
        return context.makeImage()!
    }()
    static func snapshotScene(groundColor: CGColor?) -> CGImage {
        let grid = DefaultConverter().convert(
            portrait, columns: 60, mask: MaskOptions(image: portraitMask, fallback: .originalImage(portrait, sizing: .fill), groundColor: groundColor))
        return grid.renderImage(
            font: .courierPrime(size: 8), backgroundColor: black, scale: 1,
            composition: CompositionOptions(background: .original(portrait, sizing: .fill)))
    }

    /// Mixed-path arms: even threads run the first site, odd threads the second.
    static let mixed: [String: (String, String)] = [
        "mixed-tile-glyph": ("tile-brick", "glyph-translucent"),
        "mixed-pixelart-glyph": ("tile-pixelart", "glyph-translucent"),
        "mixed-braille-glyph": ("braille-draw", "glyph-translucent"),
        "mixed-overlay-tile": ("overlay-image", "tile-pixelart"),
        "mixed-read-glyph": ("read-rgba8", "glyph-translucent"),
        "mixed-mask-glyph": ("mask-sample", "glyph-translucent"),
        "mixed-encoder-glyph": ("encoder-draw", "glyph-translucent"),
        "mixed-owned-glyph": ("owned-bitmap", "glyph-translucent"),
        "mixed-ellipse-glyph": ("helper-ellipse", "glyph-translucent"),
        "mixed-ctline-glyph": ("helper-ctline", "glyph-translucent"),
        "mixed-gradient-glyph": ("helper-gradient-stroke", "glyph-translucent"),
        "mixed-ctline-tile": ("helper-ctline", "tile-brick"),
    ]

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }

    final class Tally: @unchecked Sendable {
        let lock = NSLock()
        var runs: [String: Int] = [:]
        var bad: [String: Int] = [:]
        func add(_ name: String, _ ok: Bool) {
            lock.lock()
            runs[name, default: 0] += 1
            if !ok { bad[name, default: 0] += 1 }
            lock.unlock()
        }
    }

    @Test(.enabled(if: outDir != nil && !sites.isEmpty)) func sitesConcurrency() throws {
        let lookup = Dictionary(uniqueKeysWithValues: Self.table.map { ($0.0, $0.1) })
        let requested = Self.sites == "all" ? Self.table.map(\.0) + Self.mixed.keys.sorted() : Self.sites.split(separator: ",").map(String.init)
        var lines: [String] = ["sites rounds=\(Self.rounds) threads=\(Self.threads) per site"]
        var refs: [String: [UInt8]] = [:]
        for (name, body) in Self.table { refs[name] = autoreleasepool { body() } }
        // Serial determinism control: a second serial draw equals the first.
        for (name, body) in Self.table where autoreleasepool(invoking: { body() }) != refs[name] {
            lines.append("SERIAL NONDETERMINISM \(name)")
        }
        let refBox = UnsafeSendableBox(refs)
        let tally = Tally()
        let started = Date()
        for name in requested {
            let pair: (String, String) = Self.mixed[name] ?? (name, name)
            guard let first = lookup[pair.0], let second = lookup[pair.1] else {
                lines.append("UNKNOWN \(name)")
                continue
            }
            let siteStart = Date()
            for _ in 0..<Self.rounds {
                DispatchQueue.concurrentPerform(iterations: Self.threads) { k in
                    autoreleasepool {
                        let site = k % 2 == 0 ? pair.0 : pair.1
                        let got = (k % 2 == 0 ? first : second)()
                        tally.add(name == site ? name : "\(name):\(site)", got == refBox.value[site])
                    }
                }
                if Self.footprint() > Self.footprintLimit {
                    lines.append("ABORT footprint at \(name)")
                    Issue.record("footprint guard")
                    break
                }
            }
            lines.append(String(format: "  %@ %.1f s", name, Date().timeIntervalSince(siteStart)))
        }
        for key in tally.runs.keys.sorted() {
            let runs = tally.runs[key]!, bad = tally.bad[key] ?? 0
            lines.append("RESULT \(key): \(bad)/\(runs) mismatched (\(String(format: "%.3f", 100 * Double(bad) / Double(runs)))%)")
        }
        lines.append(String(format: "done in %.1f s", Date().timeIntervalSince(started)))
        try lines.joined(separator: "\n").appending("\n").write(toFile: Self.outDir! + "/sites-\(Self.env["ASKI112_LABEL"] ?? "run").txt", atomically: true, encoding: .utf8)
    }
}

struct UnsafeSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
