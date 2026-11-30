import CoreGraphics
import CoreImage
import Darwin
import Foundation
import ImageIO
import Testing
@testable import Aski

/// ASKI-115: Core Image reads a lazily decoded ImageIO image through its own decode
/// until about 256 such reads are alive in one process, then switches to another
/// decode. Aski's output for a caller's ImageIO-backed image must not depend on that
/// process state.
@Suite(.serialized) struct ImageIODecodeStabilityTests {
    /// Reads held at once; the switch was observed from read 257 on (M5 Max, macOS 27.2).
    private static let liveReads = 300
    private static let footprintLimit: UInt64 = 4 << 30

    @Test func renderIgnoresLiveCoreImageReads() async throws {
        let jpeg = Self.makeJPEG(width: 64, height: 85)
        let controlBefore = try Self.directCoreImageRead(jpeg)
        let before = try await Self.renderAll(jpeg)
        let held = try Self.holdLiveCoreImageReads(of: jpeg)
        let controlAfter = try Self.directCoreImageRead(jpeg)
        let after = try await Self.renderAll(jpeg)
        withExtendedLifetime(held) {}

        // Without the switch this test proves nothing; it needs a new trigger then.
        #expect(
            Self.differingBytes(controlBefore, controlAfter) > 0,
            "a direct CIImage(cgImage:) read of the JPEG did not change once \(Self.liveReads) reads were alive")
        for (name, bytes) in before {
            let changed = Self.differingBytes(bytes, after[name] ?? [])
            #expect(changed == 0, "\(name): \(changed) of \(bytes.count) bytes changed once \(Self.liveReads) Core Image reads were alive")
        }
    }

    /// The copy keeps a 16-bit Display P3 PNG and a float extended-range TIFF as they are.
    @Test(arguments: [LayoutCase.sixteenBitDisplayP3, .floatExtendedLinearSRGB])
    func materializeKeepsPixelFormat(_ layout: LayoutCase) throws {
        let image = try Self.lazyImage(layout.encoded())
        #expect(image.bitsPerComponent == layout.bitsPerComponent)
        switch layout {
        case .sixteenBitDisplayP3: #expect(image.colorSpace?.name == CGColorSpace.displayP3)
        case .floatExtendedLinearSRGB: #expect(image.bitmapInfo.contains(.floatComponents))
        }
        let copy = OwnedBitmapImage.materialize(image)
        #expect(copy !== image)
        #expect(copy.width == image.width && copy.height == image.height)
        #expect(copy.bitsPerComponent == image.bitsPerComponent)
        #expect(copy.bitsPerPixel == image.bitsPerPixel)
        #expect(copy.bytesPerRow == image.bytesPerRow)
        #expect(copy.bitmapInfo == image.bitmapInfo)
        #expect(copy.colorSpace.map { CFEqual($0, image.colorSpace) } == true)
        #expect(try Self.pixels(copy) == Self.pixels(image))
    }

    enum LayoutCase: String, CustomTestStringConvertible, Sendable {
        case sixteenBitDisplayP3
        case floatExtendedLinearSRGB

        var testDescription: String { rawValue }
        var bitsPerComponent: Int { self == .sixteenBitDisplayP3 ? 16 : 32 }
        var colorSpaceName: CFString {
            self == .sixteenBitDisplayP3 ? CGColorSpace.displayP3 : CGColorSpace.extendedLinearSRGB
        }

        /// A 16 x 8 gradient written as 16-bit PNG or 32-bit float TIFF.
        func encoded() throws -> Data {
            let width = 16
            let height = 8
            let space = try #require(CGColorSpace(name: colorSpaceName))
            let float = self == .floatExtendedLinearSRGB
            let bitmapInfo =
                float
                ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
                : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            let context = try #require(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: bitsPerComponent,
                    bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo))
            for x in 0..<width {
                // Float values above 1 exercise the extended range.
                let value = CGFloat(x) / CGFloat(width - 1) * (float ? 2 : 1)
                context.setFillColor(CGColor(colorSpace: space, components: [value, 1 - min(value, 1), 0.25, 1])!)
                context.fill(CGRect(x: x, y: 0, width: 1, height: height))
            }
            let data = NSMutableData()
            let type = (float ? "public.tiff" : "public.png") as CFString
            let destination = try #require(CGImageDestinationCreateWithData(data, type, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return data as Data
        }
    }

    private static func renderAll(_ jpeg: Data) async throws -> [String: [UInt8]] {
        let font = ASCIIFont.system(size: 8)
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        var outputs: [String: [UInt8]] = [:]

        var source = try lazyImage(jpeg)
        var grid = DefaultConverter().convert(source, columns: 10)
        outputs["ascii-original"] = try await pixels(
            grid.renderImage(
                font: font, backgroundColor: black, scale: 1,
                composition: CompositionOptions(background: .original(source, sizing: .fill))))

        source = try lazyImage(jpeg)
        outputs["ascii-blurred"] = try await pixels(
            grid.renderImage(
                font: font, backgroundColor: black, scale: 1,
                composition: CompositionOptions(
                    background: .blurred(source, radius: 2, opacity: 0.8, sizing: .fit))))

        source = try lazyImage(jpeg)
        grid = DefaultConverter().convert(
            source, columns: 10,
            mask: MaskOptions(image: circleMask(), fallback: .originalImage(source, sizing: .stretch)))
        outputs["ascii-mask-fallback"] = try await pixels(
            grid.renderImage(
                font: font, backgroundColor: black, scale: 1,
                composition: CompositionOptions(background: .solid(black))))

        source = try lazyImage(jpeg)
        let tiles = TileGridConverter(palette: .adaptive(maxColors: 8)).convert(
            source, columns: 8,
            mask: MaskOptions(image: circleMask(), fallback: .originalImage(source, sizing: .fill)))
        outputs["tile-original-and-mask-fallback"] = try await pixels(
            tiles.renderImage(
                mode: .pixelArt, scale: 6, backgroundColor: black,
                composition: CompositionOptions(background: .original(source, sizing: .fill))))
        return outputs
    }

    /// Keeps \(liveReads) reads of fresh ImageIO images alive: each image, its CIImage
    /// and a rendered output, as a gallery that keeps renders around would.
    private static func holdLiveCoreImageReads(of jpeg: Data) throws -> [(CGImage, CIImage, CGImage)] {
        let context = EffectsRenderEngine.shared.context
        var held: [(CGImage, CIImage, CGImage)] = []
        for _ in 0..<liveReads {
            try autoreleasepool {
                let image = try lazyImage(jpeg)
                let ci = CIImage(cgImage: image)
                let output = try #require(context.createCGImage(ci, from: ci.extent))
                held.append((image, ci, output))
            }
            let footprint = physFootprint()
            try #require(footprint < footprintLimit, "footprint \(footprint >> 20) MB above the guard")
        }
        return held
    }

    /// A plain Core Image read of a fresh ImageIO image, outside Aski.
    private static func directCoreImageRead(_ jpeg: Data) throws -> [UInt8] {
        try autoreleasepool {
            let ci = CIImage(cgImage: try lazyImage(jpeg))
            return try pixels(try #require(EffectsRenderEngine.shared.context.createCGImage(ci, from: ci.extent)))
        }
    }

    private static func differingBytes(_ lhs: [UInt8], _ rhs: [UInt8]) -> Int {
        guard lhs.count == rhs.count else { return max(lhs.count, rhs.count) }
        return zip(lhs, rhs).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
    }

    private static func pixels(_ image: CGImage) throws -> [UInt8] {
        let data = try #require(image.dataProvider?.data)
        return [UInt8](data as Data)
    }

    /// A lazily decoded ImageIO image, as an app gets from CGImageSourceCreateImageAtIndex.
    private static func lazyImage(_ jpeg: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// A small JPEG with gradients and seeded noise, so decoders that round differently disagree.
    private static func makeJPEG(width: Int, height: Int) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for y in 0..<height {
            for x in 0..<width {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let noise = Int(state >> 59)
                let offset = y * width * 4 + x * 4
                pixels[offset] = UInt8(truncatingIfNeeded: x * 255 / (width - 1) + noise)
                pixels[offset + 1] = UInt8(truncatingIfNeeded: y * 255 / (height - 1) + noise)
                pixels[offset + 2] = UInt8(truncatingIfNeeded: (x + y) * 2 + noise * 3)
                pixels[offset + 3] = 255
            }
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(
            destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private static func circleMask() -> CGImage {
        let context = CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: 6, y: 6, width: 20, height: 20))
        return context.makeImage()!
    }

    private static func physFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
}
