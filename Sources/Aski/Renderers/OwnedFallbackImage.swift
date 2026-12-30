import CoreGraphics
import UniformTypeIdentifiers

/// An `.originalImage` mask fallback held in memory Aski owns, ready for the per-cell overlay
/// draws inside `RasterDrawLock`.
///
/// ASKI-118: a caller's `CGImage` can put work off until it is drawn (an ImageIO decode, a
/// deferred Core Image render, a data-provider callback). Creating this value, once per
/// render and before the lock is taken, does that work; `draw(in:)` reads only owned bytes.
/// Core Graphics does not report whether an image is already plain memory, so every image is
/// prepared. For one backed by `CFData`, reading the bytes costs next to nothing.
///
/// The prepared image has to reproduce the pixels of drawing the caller's image directly:
///
/// - Usually it keeps the image's size and pixel layout, so the per-cell draws resample the
///   same samples. A mask attached to the image is not part of its bytes and is read
///   separately.
/// - ImageIO decodes a JPEG at reduced resolution when Core Graphics draws it at half its
///   size or less, and no API exposes that decode. A JPEG drawn smaller than its size is
///   therefore resampled once onto the output's pixel grid.
internal struct OwnedFallbackImage {
    private enum Storage {
        /// The whole image, drawn into `drawRect`.
        case source(CGImage)
        /// The image already resampled into a bitmap that matches the output pixel for pixel.
        case output(CGImage)
    }

    private let storage: Storage
    private let drawRect: CGRect
    private let isFlipped: Bool

    /// Returns nil when a bitmap cannot be created. The caller's image must not be drawn
    /// under the lock instead.
    ///
    /// - Parameters:
    ///   - canvas: The rectangle `sizing` places the image in, in the context's user space.
    ///   - context: The context the overlay will draw into, with its final transform.
    ///   - isFlipped: Whether that transform has its origin at the top left.
    init?(_ image: CGImage, sizing: BackgroundSizing, canvas: CGRect, context: CGContext, isFlipped: Bool = false) {
        let drawRect = ASCIIGrid.fallbackImageRect(image: image, sizing: sizing, canvas: canvas)
        let storage: Storage? = autoreleasepool {
            let outputSize = drawRect.applying(context.ctm).size
            if image.utType == UTType.jpeg.identifier as CFString,
                outputSize.width < CGFloat(image.width), outputSize.height < CGFloat(image.height)
            {
                return Self.resampled(image, in: drawRect, isFlipped: isFlipped, for: context).map(Storage.output)
            }
            return Self.sourceCopy(of: image).map(Storage.source)
        }
        guard let storage else { return nil }
        self.storage = storage
        self.drawRect = drawRect
        self.isFlipped = isFlipped
    }

    /// Draws the image with the context's current clip and alpha.
    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        switch storage {
        case .source(let image):
            Self.draw(image, in: drawRect, isFlipped: isFlipped, context: context)
        case .output(let image):
            context.clip(to: drawRect)
            context.concatenate(context.ctm.inverted())
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    private static func draw(_ image: CGImage, in rect: CGRect, isFlipped: Bool, context: CGContext) {
        if isFlipped {
            context.translateBy(x: 0, y: rect.maxY + rect.minY)
            context.scaleBy(x: 1, y: -1)
        }
        context.draw(image, in: rect)
    }

    /// The image drawn once with the overlay's transform into a bitmap of the output's size
    /// and color space. Edges are not antialiased here: `draw(in:)` clips to `drawRect` under
    /// the lock, which antialiases them.
    private static func resampled(_ image: CGImage, in rect: CGRect, isFlipped: Bool, for output: CGContext) -> CGImage? {
        guard
            let colorSpace = output.colorSpace,
            let context = CGContext(
                data: nil,
                width: output.width,
                height: output.height,
                bitsPerComponent: 8,
                bytesPerRow: output.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }
        context.concatenate(output.ctm)
        context.setShouldAntialias(false)
        draw(image, in: rect, isFlipped: isFlipped, context: context)
        return context.makeImage()
    }

    /// A copy with the image's size that draws the same colors and coverage.
    private static func sourceCopy(of image: CGImage) -> CGImage? {
        if image.isMask {
            return stencilCopy(of: image)
        }
        guard let copy = OwnedBitmapImage.providerCopy(of: image) else {
            return bitmapCopy(of: image)
        }
        guard let drawn = OwnedBitmapImage.coverageContext(of: image), let coverage = drawn.data else {
            return nil
        }
        let byteCount = drawn.bytesPerRow * drawn.height
        if isOpaque(coverage, count: byteCount) {
            return copy
        }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            // Without alpha of its own, the image's coverage is the attached mask.
            guard
                let data = CFDataCreate(nil, coverage.assumingMemoryBound(to: UInt8.self), byteCount),
                let provider = CGDataProvider(data: data),
                let mask = CGImage(
                    width: image.width,
                    height: image.height,
                    bitsPerComponent: 8,
                    bitsPerPixel: 8,
                    bytesPerRow: drawn.bytesPerRow,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: [],
                    provider: provider,
                    decode: nil,
                    shouldInterpolate: image.shouldInterpolate,
                    intent: .defaultIntent
                )
            else {
                return nil
            }
            return copy.masking(mask)
        default:
            // The image's own alpha is in the copied bytes; any other coverage is a mask.
            guard let copied = OwnedBitmapImage.coverageContext(of: copy), let copiedCoverage = copied.data else {
                return nil
            }
            let isSame = hasSameCoverage(coverage, copiedCoverage, rowBytes: drawn.bytesPerRow, rows: drawn.height)
            return isSame ? copy : bitmapCopy(of: image)
        }
    }

    /// Whether every byte is 255: the first is, and each equals the one after it.
    private static func isOpaque(_ coverage: UnsafeMutableRawPointer, count: Int) -> Bool {
        coverage.load(as: UInt8.self) == 255 && memcmp(coverage, coverage + 1, count - 1) == 0
    }

    /// Whether no byte differs by more than one level. Core Graphics can round one alpha
    /// sample differently for a callback provider and for a copy of the same bytes.
    private static func hasSameCoverage(
        _ lhs: UnsafeMutableRawPointer, _ rhs: UnsafeMutableRawPointer, rowBytes: Int, rows: Int
    ) -> Bool {
        (0..<rows).allSatisfy { row in
            let offset = row * rowBytes
            if memcmp(lhs + offset, rhs + offset, rowBytes) == 0 { return true }
            return (offset..<offset + rowBytes).allSatisfy { index in
                abs(Int(lhs.load(fromByteOffset: index, as: UInt8.self)) - Int(rhs.load(fromByteOffset: index, as: UInt8.self))) <= 1
            }
        }
    }

    private static func stencilCopy(of image: CGImage) -> CGImage? {
        guard let data = image.dataProvider?.data, let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            maskWidth: image.width,
            height: image.height,
            bitsPerComponent: image.bitsPerComponent,
            bitsPerPixel: image.bitsPerPixel,
            bytesPerRow: image.bytesPerRow,
            provider: provider,
            decode: image.decode,
            shouldInterpolate: image.shouldInterpolate
        )
    }

    /// The image drawn at its own size into a half-float bitmap: for an image with both its
    /// own alpha and an attached mask, and for one whose bytes Core Graphics does not expose.
    /// Premultiplying again can move an output channel by a level or two.
    private static func bitmapCopy(of image: CGImage) -> CGImage? {
        let sourceSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        guard
            let colorSpace = sourceSpace ?? CGColorSpace(name: CGColorSpace.extendedSRGB),
            let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 16,
                bytesPerRow: image.width * 8,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    | CGBitmapInfo.floatComponents.rawValue
                    | CGBitmapInfo.byteOrder16Little.rawValue
            )
        else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
