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
/// process state, and must equal the render of an owned bitmap of the decode Core
/// Graphics exposes (the canonical decode).
@Suite(.serialized) struct ImageIODecodeStabilityTests {
    /// Reads held at once; the switch was observed from read 257 on (M5 Max, macOS 27.2).
    private static let liveReads = 300
    private static let footprintLimit: UInt64 = 4 << 30

    /// On a host where Core Image does not switch decodes, the positive control is only
    /// recorded as a warning, and the test still checks that every render equals the
    /// render of the canonical-decode bitmap.
    @Test func renderIgnoresLiveCoreImageReads() async throws {
        let jpeg = Self.makeJPEG(width: 64, height: 85)
        let canonical = try await Self.renderAll { try Self.ownedCopy(Self.lazyImage(jpeg)) }
        let controlBefore = try Self.directCoreImageRead(jpeg)
        let before = try await Self.renderAll { try Self.lazyImage(jpeg) }
        let held = try Self.holdLiveCoreImageReads(of: jpeg)
        let controlAfter = try Self.directCoreImageRead(jpeg)
        let after = try await Self.renderAll { try Self.lazyImage(jpeg) }
        withExtendedLifetime(held) {}

        if Self.differingBytes(controlBefore, controlAfter) == 0 {
            Issue.record(
                "A direct CIImage(cgImage:) read of the JPEG did not change once \(Self.liveReads) reads were alive; only the canonical-decode check is meaningful on this host",
                severity: .warning)
        }
        for (name, bytes) in before {
            let changed = Self.differingBytes(bytes, after[name] ?? [])
            #expect(changed == 0, "\(name): \(changed) of \(bytes.count) bytes changed once \(Self.liveReads) Core Image reads were alive")
            let offCanonical = Self.differingBytes(bytes, canonical[name] ?? [])
            #expect(offCanonical == 0, "\(name): \(offCanonical) of \(bytes.count) bytes differ from the canonical-decode render")
        }
    }

    /// An ImageIO image with an attached mask keeps its transparency as a background.
    @Test(arguments: [MaskCase.imageMask, .colorMask])
    func maskedImageIOBackgroundKeepsTransparency(_ maskCase: MaskCase) throws {
        let jpeg = Self.makeJPEG(width: 64, height: 85)
        let masked = try maskCase.apply(to: Self.lazyImage(jpeg))
        #expect(masked.utType != nil)
        let extent = CGRect(x: 0, y: 0, width: masked.width, height: masked.height)
        let resolved = try #require(BackgroundResolver().resolve(.original(masked, sizing: .stretch), outputExtent: extent))
        let rendered = try Self.alpha(Self.pixels(Self.render(resolved, extent: extent)))
        let direct = try Self.alpha(Self.pixels(Self.render(CIImage(cgImage: masked), extent: extent)))
        #expect(direct.contains(0), "the mask fixture leaves no transparent pixel")
        #expect(Self.differingBytes(rendered, direct) == 0)
    }

    enum MaskCase: String, CustomTestStringConvertible, Sendable {
        case imageMask
        case colorMask

        var testDescription: String { rawValue }

        func apply(to image: CGImage) throws -> CGImage {
            switch self {
            case .imageMask: try #require(image.masking(ImageIODecodeStabilityTests.circleMask()))
            case .colorMask: try #require(image.copy(maskingColorComponents: [0, 128, 0, 255, 0, 255]))
            }
        }
    }

    /// A headroom-tagged bitmap is left alone, so its headroom reaches Core Image. Compared
    /// through an extended-range render and a headroom tone map, which reads the headroom.
    @Test func headroomTaggedBitmapBackgroundIsUnchanged() throws {
        let tagged = try Self.headroomBitmap()
        #expect(tagged.contentHeadroom == 2.4)
        #expect(OwnedBitmapImage.materialize(tagged) === tagged)
        try Self.expectSameHDRBackground(tagged, as: CIImage(cgImage: tagged))
    }

    /// A gain-map image decoded to HDR by ImageIO is copied with its content headroom and
    /// renders as the canonical-decode bitmap with that headroom.
    @Test(arguments: [GainMapContainer.jpeg, .heic])
    func hdrImageIOBackgroundKeepsHeadroom(_ container: GainMapContainer) throws {
        let hdr = try container.decodedToHDR()
        #expect(hdr.utType != nil)
        #expect(hdr.contentHeadroom > 2)
        let copy = OwnedBitmapImage.materialize(hdr)
        #expect(copy !== hdr)
        #expect(copy.contentHeadroom == hdr.contentHeadroom)
        #expect(copy.shouldToneMap == hdr.shouldToneMap)
        try Self.expectSameHDRBackground(hdr, as: CIImage(cgImage: Self.ownedCopy(hdr)))
    }

    enum GainMapContainer: String, CustomTestStringConvertible, Sendable {
        case jpeg
        case heic

        var testDescription: String { rawValue }

        /// An SDR base plus the headroom bitmap as HDR, read back with
        /// kCGImageSourceDecodeToHDR so ImageIO returns the HDR decode with its headroom.
        func decodedToHDR() throws -> CGImage {
            let base = CIImage(cgImage: ImageIODecodeStabilityTests.gradientBitmap(width: 64, height: 32))
            let hdr = CIImage(cgImage: try ImageIODecodeStabilityTests.headroomBitmap())
                .transformed(by: CGAffineTransform(scaleX: 4, y: 4))
            let context = CIContext()
            let encoded =
                switch self {
                case .jpeg:
                    context.jpegRepresentation(of: base, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [.hdrImage: hdr])
                case .heic:
                    context.heifRepresentation(
                        of: base, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, options: [.hdrImage: hdr])
                }
            let data = try #require(encoded)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(
                CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceDecodeRequest: kCGImageSourceDecodeToHDR] as CFDictionary))
        }
    }

    /// Images ImageIO did not create keep the direct Core Image path.
    @Test func nonImageIOImagesAreNotCopied() throws {
        let jpeg = Self.makeJPEG(width: 64, height: 85)
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let thumbnail = try #require(
            CGImageSourceCreateThumbnailAtIndex(
                source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 40] as CFDictionary))
        let cropped = try #require(try Self.lazyImage(jpeg).cropping(to: CGRect(x: 0, y: 0, width: 32, height: 32)))
        for image in [Self.circleMask(), thumbnail, cropped, try Self.ownedCopy(Self.lazyImage(jpeg))] {
            #expect(image.utType == nil)
            #expect(OwnedBitmapImage.materialize(image) === image)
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
        #expect(copy.contentHeadroom == image.contentHeadroom)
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

    private static func renderAll(_ makeSource: () throws -> CGImage) async throws -> [String: [UInt8]] {
        let font = ASCIIFont.system(size: 8)
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        var outputs: [String: [UInt8]] = [:]

        var source = try makeSource()
        var grid = DefaultConverter().convert(source, columns: 10)
        outputs["ascii-original"] = try await pixels(
            grid.renderImage(
                font: font, backgroundColor: black, scale: 1,
                composition: CompositionOptions(background: .original(source, sizing: .fill))))

        source = try makeSource()
        outputs["ascii-blurred"] = try await pixels(
            grid.renderImage(
                font: font, backgroundColor: black, scale: 1,
                composition: CompositionOptions(
                    background: .blurred(source, radius: 2, opacity: 0.8, sizing: .fit))))

        source = try makeSource()
        grid = DefaultConverter().convert(
            source, columns: 10,
            mask: MaskOptions(image: circleMask(), fallback: .originalImage(source, sizing: .stretch)))
        outputs["ascii-mask-fallback"] = try await pixels(
            grid.renderImage(
                font: font, backgroundColor: black, scale: 1,
                composition: CompositionOptions(background: .solid(black))))

        source = try makeSource()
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

    /// The active pixel bytes, row by row; row padding is not part of the image.
    private static func pixels(_ image: CGImage) throws -> [UInt8] {
        try #require(image.bitsPerPixel.isMultiple(of: 8))
        let activeBytes = image.width * image.bitsPerPixel / 8
        let data = try #require(image.dataProvider?.data)
        try #require(CFDataGetLength(data) >= image.bytesPerRow * (image.height - 1) + activeBytes)
        let base = try #require(CFDataGetBytePtr(data))
        var bytes: [UInt8] = []
        bytes.reserveCapacity(activeBytes * image.height)
        for y in 0..<image.height {
            bytes.append(contentsOf: UnsafeBufferPointer(start: base + y * image.bytesPerRow, count: activeBytes))
        }
        return bytes
    }

    /// The alpha bytes of RGBA8 pixels.
    private static func alpha(_ rgba: [UInt8]) -> [UInt8] {
        stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
    }

    private static func render(_ image: CIImage, extent: CGRect) throws -> CGImage {
        try #require(
            EffectsRenderEngine.shared.context.createCGImage(
                image, from: extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
    }

    /// The canonical decode, built here rather than through `OwnedBitmapImage`: the bytes
    /// the data provider exposes, in the image's own layout and headroom.
    private static func ownedCopy(_ image: CGImage) throws -> CGImage {
        let data = try #require(image.dataProvider?.data)
        let provider = try #require(CGDataProvider(data: data))
        let space = try #require(image.colorSpace)
        let copy = try #require(
            CGImage(
                headroom: image.contentHeadroom, width: image.width, height: image.height,
                bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel, bytesPerRow: image.bytesPerRow,
                space: space, bitmapInfo: image.bitmapInfo, provider: provider, decode: image.decode,
                shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent))
        try #require(copy.contentHeadroom == image.contentHeadroom)
        return copy
    }

    /// Renders `background` through BackgroundResolver and `expected` directly, each to
    /// half-float extended linear Display P3 and through a tone map from the image's own
    /// reported content headroom to headroom 1, as an HDR-aware consumer does, and
    /// requires the same headroom and identical bytes.
    private static func expectSameHDRBackground(_ background: CGImage, as expected: CIImage) throws {
        let extent = CGRect(x: 0, y: 0, width: background.width, height: background.height)
        let resolved = try #require(BackgroundResolver().resolve(.original(background, sizing: .stretch), outputExtent: extent))
        #expect(resolved.contentHeadroom == expected.contentHeadroom)
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        let context = EffectsRenderEngine.shared.context
        let stages: [(String, (CIImage) -> CIImage)] = [("extended", { $0 }), ("tone-mapped", Self.toneMapToSDR)]
        for (stage, transform) in stages {
            let actual = try #require(context.createCGImage(transform(resolved), from: extent, format: .RGBAh, colorSpace: space))
            let wanted = try #require(context.createCGImage(transform(expected), from: extent, format: .RGBAh, colorSpace: space))
            let changed = differingBytes(try pixels(actual), try pixels(wanted))
            #expect(changed == 0, "\(stage): \(changed) bytes differ")
        }
    }

    private static func toneMapToSDR(_ image: CIImage) -> CIImage {
        image.applyingFilter(
            "CIToneMapHeadroom", parameters: ["inputSourceHeadroom": image.contentHeadroom, "inputTargetHeadroom": 1.0])
    }

    /// A 16 x 8 float bitmap in extended linear Display P3 with values up to 2.4, tagged
    /// with content headroom 2.4.
    static func headroomBitmap() throws -> CGImage {
        let width = 16
        let height = 8
        var samples = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value = Float(x) / Float(width - 1) * 2.4
                let offset = (y * width + x) * 4
                samples[offset] = value
                samples[offset + 1] = value * 0.5
                samples[offset + 2] = 0.2
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes: samples, count: samples.count * 4) as CFData))
        return try #require(
            CGImage(
                headroom: 2.4, width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16,
                space: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    /// A lazily decoded ImageIO image, as an app gets from CGImageSourceCreateImageAtIndex.
    static func lazyImage(_ jpeg: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// A small JPEG with gradients and seeded noise, so decoders that round differently disagree.
    static func makeJPEG(width: Int, height: Int) -> Data {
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

    /// An opaque 8-bit sRGB horizontal gradient made in a bitmap context.
    static func gradientBitmap(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for x in 0..<width {
            context.setFillColor(red: CGFloat(x) / CGFloat(width), green: 0.5, blue: 0.2, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        return context.makeImage()!
    }

    static func circleMask() -> CGImage {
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
