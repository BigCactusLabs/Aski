import Accelerate
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Aski

/// ASKI-118: an `.originalImage` mask fallback is prepared before RasterDrawLock is taken,
/// so work the caller's image defers to draw time never runs under the lock, and the
/// overlay keeps the pixels of drawing that image directly.
@Suite(.serialized) struct FallbackImageLockTests {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    private static let background = CGColor(red: 0.1, green: 0.4, blue: 0.7, alpha: 1)
    /// A stencil is painted in the background color, so it shows only over a translucent one.
    private static let translucentBackground = CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 0.5)
    private static let font = ASCIIFont.system(size: 10)

    // MARK: - Data providers

    /// Bytes served through a data-provider callback. Every read checks whether the thread that
    /// created the source, which is also the one that renders with it, holds RasterDrawLock at
    /// that moment. A render on another thread that holds the lock does not count.
    private final class ProbedSource: @unchecked Sendable {
        let bytes: [UInt8]
        #if DEBUG
            private let renderThreadID = RasterDrawLock.currentThreadID
            private var isLockHeld: Bool { RasterDrawLock.holderThreadID == renderThreadID }
        #else
            private var isLockHeld: Bool { false }
        #endif
        private let state = NSLock()
        private var reads = 0
        private var lockWasHeld = false

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        var result: (reads: Int, lockWasHeld: Bool) { state.withLock { (reads, lockWasHeld) } }

        func willRead() {
            let isHeld = isLockHeld
            state.withLock {
                reads += 1
                lockWasHeld = lockWasHeld || isHeld
            }
        }

        func provider() -> CGDataProvider {
            var callbacks = CGDataProviderDirectCallbacks(
                version: 0, getBytePointer: nil, releaseBytePointer: nil,
                getBytesAtPosition: { info, buffer, position, count in
                    let source = Unmanaged<ProbedSource>.fromOpaque(info!).takeUnretainedValue()
                    source.willRead()
                    let available = min(count, source.bytes.count - Int(position))
                    guard available > 0 else { return 0 }
                    source.bytes.withUnsafeBytes { buffer.copyMemory(from: $0.baseAddress! + Int(position), byteCount: available) }
                    return available
                },
                releaseInfo: { Unmanaged<ProbedSource>.fromOpaque($0!).release() })
            return CGDataProvider(
                directInfo: Unmanaged.passRetained(self).toOpaque(), size: off_t(bytes.count), callbacks: &callbacks)!
        }
    }

    /// Interleaved samples with detail at every scale; the last of four channels is a
    /// horizontal alpha ramp when `alpha` is set, premultiplied into the others.
    private static func samples(_ width: Int, _ height: Int, channels: Int, alpha: Bool = false) -> [UInt8] {
        var state: UInt64 = 42
        var bytes = [UInt8](repeating: 0, count: width * height * channels)
        for y in 0..<height {
            for x in 0..<width {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let coverage = alpha ? x * 255 / (width - 1) : 255
                for channel in 0..<channels {
                    let index = (y * width + x) * channels + channel
                    if channels == 4, channel == 3 {
                        bytes[index] = UInt8(coverage)
                    } else {
                        let value = (x * (channel + 1) + y * 2) / 7 % 200 + Int(state >> UInt64(20 + 8 * channel) & 31)
                        bytes[index] = UInt8(value * coverage / 255)
                    }
                }
            }
        }
        return bytes
    }

    private static func image(
        _ provider: CGDataProvider, _ width: Int, _ height: Int, channels: Int, space: CGColorSpace, alpha: CGImageAlphaInfo,
        interpolates: Bool = true
    ) -> CGImage {
        CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * channels, bytesPerRow: width * channels,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue), provider: provider,
            decode: nil, shouldInterpolate: interpolates, intent: .defaultIntent)!
    }

    /// An opaque gray image with 1, 2 or 4 bits per pixel.
    private static func packedGray(_ width: Int, _ height: Int, bits: Int) -> CGImage {
        packedGray(ProbedSource(samples((width * bits + 7) / 8, height, channels: 1)), width, height, bits: bits)
    }

    private static func packedGray(_ source: ProbedSource, _ width: Int, _ height: Int, bits: Int) -> CGImage {
        CGImage(
            width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits, bytesPerRow: (width * bits + 7) / 8,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: source.provider(), decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
    }

    private static func packedStencil(_ width: Int, _ height: Int, bits: Int) -> CGImage {
        let rowBytes = (width * bits + 7) / 8
        let bytes = Data((0..<rowBytes * height).map { UInt8(truncatingIfNeeded: $0 * 39) })
        return CGImage(
            maskWidth: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits, bytesPerRow: rowBytes,
            provider: CGDataProvider(data: bytes as CFData)!, decode: nil, shouldInterpolate: true)!
    }

    private static func byteStencil(_ width: Int, _ height: Int) -> CGImage {
        let bytes = Data((0..<width * height).map { UInt8(truncatingIfNeeded: $0 * 39) })
        return CGImage(
            maskWidth: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            provider: CGDataProvider(data: bytes as CFData)!, decode: nil, shouldInterpolate: true)!
    }

    private static func opaque(_ width: Int, _ height: Int) -> CGImage {
        image(
            ProbedSource(samples(width, height, channels: 4)).provider(), width, height, channels: 4,
            space: srgb, alpha: .noneSkipLast)
    }

    private static func gray(_ width: Int, _ height: Int) -> CGImage {
        image(
            ProbedSource(samples(width, height, channels: 1)).provider(), width, height, channels: 1,
            space: CGColorSpaceCreateDeviceGray(), alpha: .none)
    }

    private static func encoded(_ image: CGImage, as type: UTType) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A fresh ImageIO image that has not been decoded.
    private static func undecoded(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    // MARK: - Grids

    private static func coverage(_ row: Int, _ column: Int) -> Float { [0, 0.25, 0.75, 1][(row + column) % 4] }

    private static func grid(
        _ fallback: MaskFallback, colorSpace: RenderColorSpace = .sRGB, alpha: Float = 0, ground: CGColor? = nil,
        columns: Int = 24, rows: Int = 9
    ) -> ASCIIGrid {
        let cells = (0..<rows).map { row in
            (0..<columns).map { column in
                ASCIICell(
                    character: "#", displayColor: SIMD3(0.9, 0.5, 0.2), alpha: alpha, brightness: 0.5,
                    coverage: coverage(row, column))
            }
        }
        return ASCIIGrid(cells: cells, colorSpace: colorSpace, maskFallback: fallback, maskGroundColor: ground)
    }

    private static func tiles(
        _ fallback: MaskFallback, colorSpace: RenderColorSpace = .sRGB, columns: Int = 24, rows: Int = 16
    ) -> TileGrid {
        let cells = (0..<rows).map { row in
            (0..<columns).map { column in
                TileCell(displayColor: SIMD3(0.9, 0.5, 0.2), alpha: 0, brightness: 0.5, coverage: coverage(row, column))
            }
        }
        return TileGrid(cells: cells, colorSpace: colorSpace, maskFallback: fallback)
    }

    // MARK: - The lock

    enum Path: String, CaseIterable, Sendable {
        case scale, exactWidth, maskGround, pixelArt, brick

        func render(_ image: CGImage) -> CGImage {
            let fallback = MaskFallback.originalImage(image, sizing: .fill)
            switch self {
            case .scale:
                return grid(fallback).renderImage(font: font, backgroundColor: background, scale: 1)
            case .exactWidth:
                return grid(fallback).renderImage(font: font, backgroundColor: background, targetPixelWidth: 120)
            case .maskGround:
                return grid(fallback, ground: CGColor(gray: 0.2, alpha: 1))
                    .renderImage(font: font, backgroundColor: background, scale: 1)
            case .pixelArt:
                return tiles(fallback).renderImage(mode: .pixelArt, cellShape: .square, scale: 6, backgroundColor: background)
            case .brick:
                return tiles(fallback).renderImage(mode: .brick, cellShape: .hex, scale: 6, backgroundColor: background)
            }
        }
    }

    // RasterDrawLock records its holder only in debug builds.
    #if DEBUG
        @Test(arguments: Path.allCases)
        func imageProviderIsNotReadUnderTheRasterLock(_ path: Path) {
            let source = ProbedSource(Self.samples(200, 100, channels: 4))
            let output = path.render(
                Self.image(source.provider(), 200, 100, channels: 4, space: Self.srgb, alpha: .noneSkipLast))
            #expect(output.width > 1)
            #expect(source.result.reads > 0)
            #expect(!source.result.lockWasHeld)
        }

        /// Images that are drawn once at the output's size instead of copied.
        @Test(arguments: Path.allCases, [false, true])
        func packedProviderIsNotReadUnderTheRasterLock(_ path: Path, isStencil: Bool) throws {
            let source = ProbedSource(Self.samples(100, 100, channels: 1))
            let image =
                isStencil
                ? try #require(
                    CGImage(
                        maskWidth: 200, height: 100, bitsPerComponent: 4, bitsPerPixel: 4, bytesPerRow: 100,
                        provider: source.provider(), decode: nil, shouldInterpolate: true))
                : Self.packedGray(source, 200, 100, bits: 4)
            let output = path.render(image)
            #expect(output.width > 1)
            #expect(source.result.reads > 0)
            #expect(!source.result.lockWasHeld)
        }

        @Test(arguments: Path.allCases)
        func maskProviderIsNotReadUnderTheRasterLock(_ path: Path) throws {
            let source = ProbedSource(Self.samples(50, 25, channels: 1))
            let mask = Self.image(source.provider(), 50, 25, channels: 1, space: CGColorSpaceCreateDeviceGray(), alpha: .none)
            let output = path.render(try #require(Self.opaque(200, 100).masking(mask)))
            #expect(output.width > 1)
            #expect(source.result.reads > 0)
            #expect(!source.result.lockWasHeld)
        }

        /// The probe itself: it reports a read under its own thread's lock, and not one that runs
        /// while another thread holds the lock.
        @Test func probeReportsOnlyItsOwnThreadsLock() {
            let source = ProbedSource([1, 2, 3, 4])
            let isLocked = DispatchSemaphore(value: 0)
            let mayUnlock = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                RasterDrawLock.withLock {
                    isLocked.signal()
                    mayUnlock.wait()
                }
            }
            isLocked.wait()
            _ = source.provider().data
            mayUnlock.signal()
            #expect(source.result.reads > 0)
            #expect(!source.result.lockWasHeld)

            RasterDrawLock.withLock { _ = source.provider().data }
            #expect(source.result.lockWasHeld)
        }
    #endif

    // MARK: - Unused bytes

    /// A hard mask that covers every cell shows none of the fallback, so a mask-ground render
    /// does not read it. One uncovered cell or a soft mask does.
    @Test func fullyCoveredMaskGroundDoesNotReadItsFallback() {
        for (isHard, hole, isRead) in [(true, false, false), (true, true, true), (false, false, true)] {
            let source = ProbedSource(Self.samples(200, 100, channels: 4))
            let image = Self.image(source.provider(), 200, 100, channels: 4, space: Self.srgb, alpha: .noneSkipLast)
            let cells = (0..<9).map { row in
                (0..<24).map { column in
                    ASCIICell(
                        character: "#", displayColor: SIMD3(0.9, 0.5, 0.2), alpha: 0.5, brightness: 0.5,
                        coverage: hole && row == 4 && column == 7 ? 0 : 1)
                }
            }
            let grid = ASCIIGrid(
                cells: cells, colorSpace: .sRGB, maskFallback: .originalImage(image, sizing: .fill),
                maskGroundColor: CGColor(gray: 0.2, alpha: 1), maskUsesHardEdges: isHard)
            let scaled = grid.renderImage(font: Self.font, backgroundColor: Self.background, scale: 1)
            let fixed = grid.renderImage(font: Self.font, backgroundColor: Self.background, targetPixelWidth: 120)
            #expect(scaled.width > 1 && fixed.width > 1)
            #expect((source.result.reads > 0) == isRead, "hard \(isHard), hole \(hole)")
        }
    }

    /// Why the fallback can be skipped: under a hard mask that covers every cell, the blend
    /// returns the same bytes whatever the inactive branch holds.
    @Test func fullyCoveredBlendIgnoresTheInactiveBranch() throws {
        let extent = CGRect(x: 0, y: 0, width: 347, height: 211)
        let covered = ASCIIGrid(
            cells: Array(
                repeating: Array(
                    repeating: ASCIICell(character: "#", displayColor: .zero, alpha: 1, brightness: 0, coverage: 1), count: 24),
                count: 9),
            colorSpace: .sRGB, maskUsesHardEdges: true)
        let mask = CoverageImageBuilder.makeASCII(grid: covered, extent: extent, useHardEdges: true)
        let provider = CGDataProvider(data: Data(Self.samples(347, 211, channels: 4, alpha: true)) as CFData)!
        let active = Self.image(provider, 347, 211, channels: 4, space: Self.srgb, alpha: .premultipliedLast)
        let blends = try [CIColor.clear, .black, .white, .red].map { color in
            let blend = MaskCompositor.blendWithMask(
                source: CIImage(cgImage: active), background: CIImage(color: color).cropped(to: extent), mask: mask, extent: extent)
            let output = try #require(
                EffectsRenderEngine.shared.context.createCGImage(blend, from: extent, format: .RGBA8, colorSpace: Self.srgb))
            return try #require(output.dataProvider?.data as Data?)
        }
        for blend in blends { #expect(blend == blends[0]) }
    }

    // MARK: - Pixels

    enum Source: String, CaseIterable, Sendable {
        // Copied in their own layout; a JPEG only when it is not drawn smaller than its size.
        case opaque, displayP3Alpha, straightAlpha, gray, cropped, croppedGray, jpeg, png, alphaPNG, png16, heic, heic10
        case indexed, palettePNG, gif
        // Drawn once at the output's size.
        case stencil, softMasked, colorKeyed, maskedJPEG, packedGray

        /// The largest channel difference from a direct draw. A single draw of the whole image
        /// resamples hard color steps differently from per-cell draws when it enlarges the
        /// image, which scale 9 does, and rounds the partial pixels at a fitted image's edges.
        func tolerance(scale: CGFloat, isFitted: Bool) -> Int {
            let isEnlarged = scale == 9
            switch self {
            case .stencil: return 2
            case .softMasked, .maskedJPEG: return isEnlarged ? 4 : isFitted ? 2 : 0
            case .colorKeyed, .packedGray: return isEnlarged ? 15 : isFitted ? 2 : 0
            case .jpeg: return isFitted && !isEnlarged ? 2 : 0
            default: return 0
            }
        }

        private static let (width, height) = (731, 517)
        private static let opaqueSamples = samples(width, height, channels: 4)
        private static let alphaSamples = samples(width, height, channels: 4, alpha: true)
        private static let graySamples = samples(width, height, channels: 1)
        private static let jpegData = Result { try encoded(opaqueImage(), as: .jpeg) }
        private static let pngData = Result { try encoded(opaqueImage(), as: .png) }
        private static let alphaPNGData = Result { try encoded(displayP3Alpha.make(), as: .png) }
        private static let palettePNGData = Result { try encoded(Source.indexed.make(), as: .png) }
        private static let gifData = Result { try encoded(Source.indexed.make(), as: .gif) }
        private static let heicData = Result { try storedHEIC("fallback-input-8bit") }
        private static let png16Data = Result { try encoded(sixteenBitImage(), as: .png) }
        private static let heic10Data = Result { try storedHEIC("fallback-input-10bit") }

        /// `opaqueImage()` and `sixteenBitImage()` as ImageIO encoded them once, so that these
        /// cases do not depend on the host's HEIC encoder.
        private static func storedHEIC(_ name: String) throws -> Data {
            try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Goldens/\(name).heic"))
        }

        /// ImageIO writes this as a 16-bit PNG.
        private static func sixteenBitImage() throws -> CGImage {
            let context = try #require(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8, space: displayP3,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
            context.draw(opaqueImage(), in: CGRect(x: 0, y: 0, width: width, height: height))
            return try #require(context.makeImage())
        }

        private static func opaqueImage() -> CGImage {
            image(
                ProbedSource(opaqueSamples).provider(), width, height, channels: 4, space: srgb,
                alpha: .noneSkipLast)
        }

        var background: CGColor { self == .stencil ? translucentBackground : FallbackImageLockTests.background }

        func make() throws -> CGImage {
            let (width, height) = (Self.width, Self.height)
            switch self {
            case .opaque: return Self.opaqueImage()
            case .displayP3Alpha:
                // Not callback-backed: Core Graphics resamples an enlarged premultiplied image
                // through another path when its bytes come from a callback, so a few samples
                // of such an image differ from a draw of the same bytes in memory.
                return image(
                    CGDataProvider(data: Data(Self.alphaSamples) as CFData)!, width, height,
                    channels: 4, space: displayP3, alpha: .premultipliedLast)
            case .straightAlpha:
                return image(
                    ProbedSource(Self.alphaSamples).provider(), width, height, channels: 4, space: srgb,
                    alpha: .last)
            case .gray:
                return image(
                    ProbedSource(Self.graySamples).provider(), width, height, channels: 1,
                    space: CGColorSpaceCreateDeviceGray(), alpha: .none)
            case .croppedGray:
                return try #require(Self.gray.make().cropping(to: CGRect(x: 33, y: 21, width: 401, height: 300)))
            case .packedGray: return FallbackImageLockTests.packedGray(width, height, bits: 4)
            case .indexed:
                let table = (0..<256).flatMap { [UInt8($0), UInt8(255 - $0), UInt8($0 / 2)] }
                let space = try #require(CGColorSpace(indexedBaseSpace: srgb, last: 255, colorTable: table))
                return image(
                    ProbedSource(Self.graySamples).provider(), width, height, channels: 1, space: space,
                    alpha: .none)
            case .stencil:
                return try #require(
                    CGImage(
                        maskWidth: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                        provider: ProbedSource(Self.graySamples).provider(), decode: nil,
                        shouldInterpolate: true))
            case .cropped:
                return try #require(
                    Self.opaqueImage().cropping(to: CGRect(x: 33, y: 21, width: 400, height: 300)))
            case .softMasked:
                return try #require(Self.opaqueImage().masking(FallbackImageLockTests.gray(200, 100)))
            case .colorKeyed:
                return try #require(
                    Self.opaqueImage().copy(maskingColorComponents: [0, 90, 0, 255, 0, 255]))
            case .jpeg: return try undecoded(Self.jpegData.get())
            case .maskedJPEG: return try #require(try Self.jpeg.make().masking(FallbackImageLockTests.gray(200, 100)))
            case .png: return try undecoded(Self.pngData.get())
            case .alphaPNG: return try undecoded(Self.alphaPNGData.get())
            case .palettePNG:
                let image = try undecoded(Self.palettePNGData.get())
                try #require(image.colorSpace?.model == .indexed)
                return image
            case .gif: return try undecoded(Self.gifData.get())
            case .heic:
                let image = try undecoded(Self.heicData.get())
                try #require(image.pixelFormatInfo == .packed && image.bitsPerComponent == 8 && image.bitsPerPixel == 32)
                return image
            case .png16: return try undecoded(Self.png16Data.get())
            case .heic10:
                let image = try undecoded(Self.heic10Data.get())
                try #require(image.pixelFormatInfo == .RGB101010)
                return image
            }
        }
    }

    /// The overlay as one direct draw of the caller's image per cell, under the lock: the
    /// renderers' sequence before ASKI-118, and the pixels they still have to produce.
    private static func directOverlay(
        width: Int, height: Int, space: CGColorSpace, transform: CGAffineTransform, cells: [(rect: CGRect, coverage: Float)],
        background: CGColor, draw: (CGContext) -> Void
    ) throws -> [UInt8] {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.concatenate(transform)
        RasterDrawLock.withLock {
            context.setFillColor(background)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height).applying(transform.inverted()))
            for cell in cells where cell.coverage < 1 {
                context.saveGState()
                context.clip(to: cell.rect)
                context.setAlpha(CGFloat(1 - cell.coverage))
                draw(context)
                context.restoreGState()
            }
        }
        return try bytes(#require(context.makeImage()))
    }

    private static func bytes(_ image: CGImage) throws -> [UInt8] {
        let data = try #require(image.dataProvider?.data as Data?)
        try #require(data.count == image.width * image.height * 4)
        return [UInt8](data)
    }

    /// Expects no channel of (render, direct) to differ by more than `tolerance`.
    private static func expectEqual(
        _ pair: ([UInt8], [UInt8]), within tolerance: Int = 0, _ label: String = "",
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard pair.0 != pair.1 else { return }
        guard pair.0.count == pair.1.count else {
            Issue.record("\(label) sizes differ", sourceLocation: sourceLocation)
            return
        }
        let render = vDSP.integerToFloatingPoint(pair.0, floatingPointType: Float.self)
        let direct = vDSP.integerToFloatingPoint(pair.1, floatingPointType: Float.self)
        let largest = Int(vDSP.maximumMagnitude(vDSP.subtract(render, direct)))
        #expect(largest <= tolerance, "\(label) differs by \(largest)", sourceLocation: sourceLocation)
    }

    /// (render, direct) bytes of the image path.
    private static func asciiPair(
        _ make: () throws -> CGImage, sizing: BackgroundSizing, scale: CGFloat, colorSpace: RenderColorSpace,
        background: CGColor = background
    ) throws -> ([UInt8], [UInt8]) {
        let image = try make()
        let grid = grid(.originalImage(image, sizing: sizing), colorSpace: colorSpace)
        let output = grid.renderImage(font: font, backgroundColor: background, scale: scale)
        let geometry = try #require(
            ASCIIGrid.renderGeometry(
                columns: grid.columns, rows: grid.rows, font: font, scale: scale, preserveSourceAspect: false))
        let (glyphWidth, glyphHeight) = (geometry.glyphWidth, geometry.glyphHeight)
        let rect = ASCIIGrid.fallbackImageRect(
            image: image, sizing: sizing,
            canvas: CGRect(x: 0, y: 0, width: CGFloat(grid.columns) * glyphWidth, height: CGFloat(grid.rows) * glyphHeight))
        let fresh = try make()
        let cells = grid.cells.enumerated().flatMap { row, line in
            line.enumerated().map { column, cell in
                (
                    rect: CGRect(
                        x: CGFloat(column) * glyphWidth, y: CGFloat(grid.rows - row - 1) * glyphHeight,
                        width: glyphWidth, height: glyphHeight),
                    coverage: cell.coverage
                )
            }
        }
        let expected = try directOverlay(
            width: output.width, height: output.height, space: colorSpace == .sRGB ? srgb : displayP3,
            transform: CGAffineTransform(scaleX: scale, y: scale), cells: cells, background: background
        ) { $0.draw(fresh, in: rect) }
        return (try bytes(output), expected)
    }

    /// (render, direct) bytes of the tile path.
    private static func tilePair(
        _ make: () throws -> CGImage, sizing: BackgroundSizing, scale: CGFloat, colorSpace: RenderColorSpace = .sRGB,
        background: CGColor = background, columns: Int = 24, rows: Int = 16
    ) throws -> ([UInt8], [UInt8]) {
        let image = try make()
        let grid = tiles(.originalImage(image, sizing: sizing), colorSpace: colorSpace, columns: columns, rows: rows)
        let output = grid.renderImage(mode: .pixelArt, cellShape: .square, scale: scale, backgroundColor: background)
        let rect = ASCIIGrid.fallbackImageRect(
            image: image, sizing: sizing, canvas: CGRect(x: 0, y: 0, width: output.width, height: output.height))
        let fresh = try make()
        let cells = grid.cells.enumerated().flatMap { row, line in
            line.enumerated().map { column, cell in
                (rect: cellBounds(column: column, row: row, shape: .square, scale: scale), coverage: cell.coverage)
            }
        }
        let expected = try directOverlay(
            width: output.width, height: output.height, space: colorSpace == .sRGB ? srgb : displayP3,
            transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(output.height)), cells: cells,
            background: background
        ) { context in
            context.translateBy(x: 0, y: rect.maxY + rect.minY)
            context.scaleBy(x: 1, y: -1)
            context.draw(fresh, in: rect)
        }
        return (try bytes(output), expected)
    }

    @Test(arguments: Source.allCases, [CGFloat(1), 2.5, 9])
    func overlayEqualsDirectDraw(_ source: Source, scale: CGFloat) throws {
        let tolerance = source.tolerance(scale: scale, isFitted: false)
        for colorSpace in [RenderColorSpace.sRGB, .displayP3] {
            for sizing in [BackgroundSizing.fill, .stretch] {
                let ascii = try Self.asciiPair(
                    source.make, sizing: sizing, scale: scale, colorSpace: colorSpace, background: source.background)
                Self.expectEqual(ascii, within: tolerance, "image path, \(sizing), \(colorSpace)")
                let tile = try Self.tilePair(
                    source.make, sizing: sizing, scale: scale * 6, colorSpace: colorSpace, background: source.background)
                Self.expectEqual(tile, within: tolerance, "tile path, \(sizing), \(colorSpace)")
            }
        }
    }

    /// With `.fit` the image can end inside a pixel.
    @Test(arguments: Source.allCases, [CGFloat(1), 2.5, 9])
    func fittedOverlayEqualsDirectDraw(_ source: Source, scale: CGFloat) throws {
        let tolerance = source.tolerance(scale: scale, isFitted: true)
        let ascii = try Self.asciiPair(
            source.make, sizing: .fit, scale: scale, colorSpace: .sRGB, background: source.background)
        Self.expectEqual(ascii, within: tolerance, "image path")
        let tile = try Self.tilePair(source.make, sizing: .fit, scale: scale * 6, background: source.background)
        Self.expectEqual(tile, within: tolerance, "tile path")
    }

    /// An image with its own alpha and an attached mask is redrawn, which may round a
    /// channel by up to two levels; losing the mask or the alpha would change far more.
    @Test func maskedAlphaImageKeepsBothCoverages() throws {
        let image = try #require(Source.displayP3Alpha.make().masking(Self.gray(200, 100)))
        for sizing in [BackgroundSizing.fill, .fit] {
            let ascii = try Self.asciiPair({ image }, sizing: sizing, scale: 1, colorSpace: .sRGB)
            Self.expectEqual(ascii, within: 2)
        }
    }

    /// The layouts OwnedFallbackImage copies, except RGB101010 (`Source.heic10`), enlarged,
    /// reduced and fitted. A copy matches exactly.
    @Test(arguments: [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast, .premultipliedFirst, .premultipliedLast, .first, .last])
    func copiedLayoutsEqualDirectDraw(_ alpha: CGImageAlphaInfo) throws {
        let (width, height) = (101, 67)
        let layouts: [(bits: Int, channels: Int, order: CGBitmapInfo)] =
            alpha == .none
            ? [(8, 1, []), (8, 3, []), (16, 3, .byteOrder16Little)]
            : [(8, 4, []), (8, 4, .byteOrder32Big), (8, 4, .byteOrder32Little), (16, 4, .byteOrder16Little)]
        for (bits, channels, order) in layouts {
            // Channels in memory order, alpha last; layouts that store alpha first rotate it there.
            var bytes = Self.samples(width, height, channels: channels, alpha: true)
            let isAlphaFirst = [.noneSkipFirst, .premultipliedFirst, .first].contains(alpha)
            if channels == 4, isAlphaFirst != (order == .byteOrder32Little) {
                for pixel in stride(from: 0, to: bytes.count, by: 4) {
                    bytes[pixel..<pixel + 4] = [bytes[pixel + 3], bytes[pixel], bytes[pixel + 1], bytes[pixel + 2]]
                }
            }
            if bits == 16 { bytes = bytes.flatMap { [$0, $0] } }
            let image = try #require(
                CGImage(
                    width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits * channels,
                    bytesPerRow: width * channels * bits / 8,
                    space: channels == 1 ? CGColorSpaceCreateDeviceGray() : Self.srgb,
                    bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue | order.rawValue),
                    provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true,
                    intent: .defaultIntent))
            for sizing in [BackgroundSizing.fill, .stretch, .fit] {
                for scale in [CGFloat(2), 7, 20] {
                    let tile = try Self.tilePair({ image }, sizing: sizing, scale: scale)
                    Self.expectEqual(tile, "\(bits) bits, \(channels) channels, order \(order.rawValue), \(sizing), \(scale)")
                }
            }
        }
    }

    /// An 8-bit image with a color table of `last + 1` entries.
    private static func indexed(
        _ width: Int, _ height: Int, indices: [UInt8], last: Int = 255, base: CGColorSpace = srgb, interpolates: Bool = true
    ) throws -> CGImage {
        let table = (0...last).flatMap { [UInt8($0 * 255 / last), UInt8(255 - $0 * 255 / last), UInt8($0 * 37 % 256)] }
        let space = try #require(CGColorSpace(indexedBaseSpace: base, last: last, colorTable: table))
        return image(
            ProbedSource(indices).provider(), width, height, channels: 1, space: space, alpha: .none, interpolates: interpolates)
    }

    /// Indexed images are copied with their color table. With `last` 150 some indices are past
    /// its end.
    @Test(arguments: [255, 150], [false, true])
    func copiedIndexedLayoutsEqualDirectDraw(last: Int, interpolates: Bool) throws {
        let indices = (0..<101 * 67).map { UInt8(truncatingIfNeeded: $0 * 39) }
        try #require(Set(indices).count == 256)
        try #require(last == 255 || indices.contains { $0 > last })
        for base in [Self.srgb, Self.displayP3, CGColorSpaceCreateDeviceRGB()] {
            let image = try Self.indexed(101, 67, indices: indices, last: last, base: base, interpolates: interpolates)
            for sizing in [BackgroundSizing.fill, .stretch, .fit] {
                for scale in [CGFloat(2), 7, 20] {
                    Self.expectEqual(try Self.tilePair({ image }, sizing: sizing, scale: scale), "\(sizing), \(scale)")
                }
            }
        }
    }

    /// An indexed crop is drawn at the output's size: a copy of its bytes, enlarged, differs
    /// from a direct draw by up to 91.
    @Test(arguments: [false, true])
    func croppedIndexedFallbackIsNotCopied(isDecoded: Bool) throws {
        let whole = try Self.indexed(101, 67, indices: Self.samples(101, 67, channels: 1))
        let image = isDecoded ? try Self.undecoded(Self.encoded(whole, as: .png)) : whole
        try #require(image.colorSpace?.model == .indexed)
        let cropped = try #require(image.cropping(to: CGRect(x: 3, y: 4, width: 51, height: 21)))
        for sizing in [BackgroundSizing.fill, .stretch, .fit] {
            for scale in [CGFloat(7), 20] {
                let tile = try Self.tilePair({ cropped }, sizing: sizing, scale: scale)
                Self.expectEqual(tile, within: 15, "\(sizing), \(scale)")
            }
        }
    }

    /// Core Graphics draws no coverage for these images into an alpha-only bitmap although
    /// they are opaque.
    @Test(arguments: [1, 2, 4])
    func packedGrayFallbackIsDrawn(bits: Int) throws {
        let image = Self.packedGray(64, 32, bits: bits)
        for scale in [CGFloat(8), 2] {
            let tile = try Self.tilePair({ image }, sizing: .stretch, scale: scale, columns: 8, rows: 4)
            Self.expectEqual(tile, "output scale \(scale)")
        }
    }

    @Test func maskWithMorePixelsThanItsImageKeepsItsDetail() throws {
        let bytes = (0..<260).flatMap { y in (0..<310).map { x in UInt8((x / 5 + y / 5) % 2 == 0 ? 255 : 10) } }
        let mask = Self.image(
            ProbedSource(bytes).provider(), 310, 260, channels: 1, space: CGColorSpaceCreateDeviceGray(),
            alpha: .none)
        let image = try #require(Self.opaque(31, 26).masking(mask))
        let tile = try Self.tilePair({ image }, sizing: .fill, scale: 12, columns: 31, rows: 26)
        Self.expectEqual(tile, within: 6)
    }

    /// The crop starts inside a byte.
    @Test(arguments: [1, 2, 4])
    func croppedPackedStencilPaintsTheSamePixels(bits: Int) throws {
        let image = try #require(
            Self.packedStencil(37, 27, bits: bits).cropping(to: CGRect(x: 1, y: 4, width: 24, height: 16)))
        let tile = try Self.tilePair({ image }, sizing: .stretch, scale: 4, background: Self.translucentBackground, columns: 6, rows: 4)
        Self.expectEqual(tile, within: 1)
    }

    @Test func fallbackKeepsItsInterpolationFlag() throws {
        let bytes = (0..<16).flatMap { y in (0..<16).flatMap { x in [UInt8](repeating: (x + y) % 2 == 0 ? 255 : 0, count: 4) } }
        let image = Self.image(
            ProbedSource(bytes).provider(), 16, 16, channels: 4, space: Self.srgb, alpha: .premultipliedLast,
            interpolates: false)
        let tile = try Self.tilePair({ image }, sizing: .stretch, scale: 2, columns: 4, rows: 4)
        Self.expectEqual(tile)
    }

    /// The fitted image is half a pixel high.
    @Test func jpegFittedBelowOnePixelEqualsDirectDraw() throws {
        let white = Self.image(
            CGDataProvider(data: Data(repeating: 255, count: 4000) as CFData)!, 100, 10, channels: 4, space: Self.srgb,
            alpha: .noneSkipLast)
        let jpeg = try Self.encoded(white, as: .jpeg)
        let tile = try Self.tilePair({ try Self.undecoded(jpeg) }, sizing: .fit, scale: 1, columns: 5, rows: 5)
        Self.expectEqual(tile)
    }

    // MARK: - Concurrency

    /// The preparation draws outside the lock, so it runs here beside renders that draw
    /// translucent glyphs, the content that corrupts concurrent Core Graphics drawing.
    @Test func concurrentFallbackRendersEqualSerialRenders() throws {
        let jpeg = try Self.encoded(Self.opaque(731, 517), as: .jpeg)
        let masked = Self.opaque(731, 517).masking(Self.gray(200, 100))!
        let draws: [@Sendable () throws -> [UInt8]] = [
            {
                let grid = Self.grid(.originalImage(try Self.undecoded(jpeg), sizing: .fit), alpha: 0.55)
                return try Self.bytes(grid.renderImage(font: Self.font, backgroundColor: Self.background, scale: 1))
            },
            {
                let grid = Self.grid(.originalImage(masked, sizing: .fill), alpha: 0.55)
                return try Self.bytes(grid.renderImage(font: Self.font, backgroundColor: Self.background, scale: 1))
            },
        ]
        let expected = try draws.map { try $0() }
        let state = NSLock()
        nonisolated(unsafe) var mismatches = 0
        DispatchQueue.concurrentPerform(iterations: 160) { iteration in
            autoreleasepool {
                let arm = iteration % draws.count
                let output = try? draws[arm]()
                if output != expected[arm] { state.withLock { mismatches += 1 } }
            }
        }
        #expect(mismatches == 0)
    }

    /// Images whose preparation draws, each paired with translucent circle tiles on the other
    /// threads. A stencil is painted in the translucent background color.
    enum ConcurrentImage: String, CaseIterable, Sendable {
        case stencil, softMasked, alphaMasked, fittedColorKeyed, fittedJPEG

        func make() throws -> CGImage {
            switch self {
            case .stencil: return FallbackImageLockTests.byteStencil(47, 51)
            case .softMasked: return try Source.softMasked.make()
            case .alphaMasked: return try #require(Source.displayP3Alpha.make().masking(FallbackImageLockTests.gray(200, 100)))
            case .fittedColorKeyed: return try Source.colorKeyed.make()
            case .fittedJPEG: return try Source.jpeg.make()
            }
        }

        var sizing: BackgroundSizing { self == .fittedColorKeyed || self == .fittedJPEG ? .fit : .stretch }
    }

    /// Set ASKI118_CONCURRENT_RENDERS to a count for a longer run than the default.
    @Test(arguments: ConcurrentImage.allCases, [false, true])
    func preparationBesideTranslucentTilesEqualsSerial(_ image: ConcurrentImage, isTiled: Bool) throws {
        let renders = ProcessInfo.processInfo.environment["ASKI118_CONCURRENT_RENDERS"].flatMap(Int.init) ?? 512
        let fallback = MaskFallback.originalImage(try image.make(), sizing: image.sizing)
        let circles = TileGrid(
            cells: (0..<12).map { row in
                (0..<24).map { column in
                    TileCell(
                        displayColor: SIMD3(0.2, 0.4, Float(column) / 24), alpha: Float((row + column) % 7) / 7, brightness: 0.3)
                }
            }, colorSpace: .sRGB)
        let drawCircles: @Sendable () -> [UInt8]? = {
            try? Self.bytes(circles.renderImage(mode: .pixelArt, cellShape: .circle, scale: 6.4))
        }
        let drawFallback: @Sendable () -> [UInt8]? = {
            try? Self.bytes(
                isTiled
                    ? Self.tiles(fallback, columns: 1, rows: 1)
                        .renderImage(mode: .pixelArt, cellShape: .square, scale: 160, backgroundColor: Self.translucentBackground)
                    : Self.grid(fallback).renderImage(font: Self.font, backgroundColor: Self.translucentBackground, scale: 1))
        }
        let expectedCircles = try #require(drawCircles())
        let expected = try #require(drawFallback())
        let state = NSLock()
        nonisolated(unsafe) var mismatches = (fallback: 0, circles: 0)
        DispatchQueue.concurrentPerform(iterations: renders) { iteration in
            autoreleasepool {
                if iteration % 8 == 0 {
                    if drawCircles() != expectedCircles { state.withLock { mismatches.circles += 1 } }
                } else if drawFallback() != expected {
                    state.withLock { mismatches.fallback += 1 }
                }
            }
        }
        #expect(mismatches == (0, 0), "of \(renders) renders, 1 in 8 of them circles: \(mismatches)")
    }

    // MARK: - Cost

    /// Prints the median render time with a 12-megapixel fallback. Run with
    /// ASKI118_TIMING=1; it asserts no budget.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ASKI118_TIMING"] != nil))
    func photoSizedFallbackTiming() throws {
        let (width, height) = (4000, 3000)
        let bytes = Data(Self.samples(width, height, channels: 4))
        let skipAlpha = Self.image(
            CGDataProvider(data: bytes as CFData)!, width, height, channels: 4, space: Self.srgb, alpha: .noneSkipLast)
        let bitmap = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: Self.srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.draw(skipAlpha, in: CGRect(x: 0, y: 0, width: width, height: height))
        let context = bitmap.makeImage()!
        let jpeg = try Self.encoded(skipAlpha, as: .jpeg)
        let heic = try Self.encoded(skipAlpha, as: .heic)
        let sources: [(String, () throws -> CGImage)] = [
            ("data-backed RGBX", { skipAlpha }), ("bitmap-context RGBA", { context }),
            ("undecoded JPEG", { try Self.undecoded(jpeg) }), ("undecoded HEIC", { try Self.undecoded(heic) }),
        ]
        for (name, make) in sources {
            for scale in [CGFloat(1), 4] {
                for tiled in [false, true] {
                    var times: [Double] = []
                    for _ in 0..<12 {
                        try autoreleasepool {
                            let fallback = MaskFallback.originalImage(try make(), sizing: .fill)
                            let grid = Self.grid(fallback, alpha: 0.8, columns: 80, rows: 30)
                            let tiles = Self.tiles(fallback, columns: 80, rows: 60)
                            let start = DispatchTime.now().uptimeNanoseconds
                            let output =
                                tiled
                                ? tiles.renderImage(mode: .pixelArt, cellShape: .square, scale: 6 * scale, backgroundColor: Self.background)
                                : grid.renderImage(font: Self.font, backgroundColor: Self.background, scale: scale)
                            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                            #expect(output.width > 1)
                        }
                    }
                    // The first two renders warm caches.
                    let median = times.dropFirst(2).sorted()[5]
                    print("ASKI118 \(name), \(tiled ? "tile" : "image") path, output scale \(scale): median \(median) ms")
                }
            }
        }
    }
}
