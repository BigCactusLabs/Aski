import CoreGraphics
import UniformTypeIdentifiers

/// An `.originalImage` mask fallback held in memory Aski owns, ready for the per-cell overlay
/// draws inside `RasterDrawLock`.
///
/// ASKI-118: a caller's `CGImage` can put work off until it is drawn (an ImageIO decode, a
/// deferred Core Image render, a data-provider callback). Creating this value, once per
/// render and before the lock is taken, does that work; `draw(in:)` reads only owned bytes.
/// Core Graphics does not report whether an image is already plain memory, so every image is
/// prepared, in one of two ways:
///
/// - A copy of the image's bytes in its own size and layout, which the per-cell draws resample
///   as they would the original. Only for the layouts below, which have parity tests in
///   `FallbackImageLockTests`, and never for a stencil (`isMask`), an image with a decode
///   array, or an image with an attached mask or masking color.
///
///   | Color model | Bits per component / pixel | Alpha | Byte order |
///   | --- | --- | --- | --- |
///   | Gray | 8 / 8 | none | default |
///   | RGB | 8 / 24 | none | default |
///   | Indexed over RGB, unless `isPossibleCrop` | 8 / 8 | none | default |
///   | RGB | 8 / 32 | skipped, premultiplied or straight; first or last | default, 32-bit big or little |
///   | RGB, integer | 16 / 48 | none | 16-bit little |
///   | RGB, integer | 16 / 64 | skipped, premultiplied or straight; first or last | 16-bit little |
///   | RGB101010 (10-bit HEIC) | 10 / 32 | skipped first | 32-bit little |
/// - Otherwise Core Graphics draws the image once, with the overlay's transform, into a bitmap
///   of the output's size, so that it applies masks, crops, decode arrays and the
///   interpolation flag itself. For a stencil that bitmap holds only its coverage, and
///   `draw(in:)` paints the color. A JPEG drawn smaller than its size also goes this way:
///   ImageIO decodes it at reduced resolution when Core Graphics draws it at half its size
///   or less, and no API exposes that decode.
internal struct OwnedFallbackImage {
    private enum Storage {
        /// The whole image, drawn into `drawRect`.
        case source(CGImage)
        /// The image already drawn into a bitmap that matches the output pixel for pixel.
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
    init?(
        _ image: CGImage,
        sizing: BackgroundSizing,
        canvas: CGRect,
        context: CGContext,
        isFlipped: Bool = false
    ) {
        let drawRect = ASCIIGrid.fallbackImageRect(image: image, sizing: sizing, canvas: canvas)
        let storage: Storage? = autoreleasepool {
            let outputSize = drawRect.applying(context.ctm).size
            let isReducedJPEG =
                image.utType == UTType.jpeg.identifier as CFString
                && outputSize.width < CGFloat(image.width) && outputSize.height < CGFloat(image.height)
            if !isReducedJPEG, Self.hasCopyableLayout(image), !Self.hasAttachedMask(image),
                let copy = OwnedBitmapImage.providerCopy(of: image)
            {
                return .source(copy)
            }
            let output =
                image.isMask
                ? Self.stencilCoverage(image, in: drawRect, isFlipped: isFlipped, for: context)
                : Self.rasterized(image, in: drawRect, isFlipped: isFlipped, for: context)
            return output.map(Storage.output)
        }
        guard let storage else { return nil }
        self.storage = storage
        self.drawRect = drawRect
        self.isFlipped = isFlipped
    }

    /// Draws the image with the context's current clip and alpha, and a stencil with its
    /// current fill color.
    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        switch storage {
        case .source(let image):
            Self.draw(image, in: drawRect, isFlipped: isFlipped, context: context)
        case .output(let image):
            // No clip to `drawRect`: the bitmap already holds the coverage of its edges.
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

    /// Whether the image has one of the layouts listed in the type's documentation.
    private static func hasCopyableLayout(_ image: CGImage) -> Bool {
        guard !image.isMask, image.decode == nil, !image.bitmapInfo.contains(.floatComponents) else { return false }
        let alpha = image.alphaInfo
        let order = image.byteOrderInfo
        if image.pixelFormatInfo == .RGB101010 {
            return image.colorSpace?.model == .rgb && image.bitsPerPixel == 32 && alpha == .noneSkipFirst && order == .order32Little
        }
        guard image.pixelFormatInfo == .packed else { return false }
        let hasFourthComponent = alpha != .none && alpha != .alphaOnly
        switch (image.colorSpace?.model, image.bitsPerComponent, image.bitsPerPixel) {
        case (.monochrome, 8, 8), (.rgb, 8, 24):
            return alpha == .none && order == .orderDefault
        case (.indexed, 8, 8):
            return alpha == .none && order == .orderDefault && image.colorSpace?.baseColorSpace?.model == .rgb
                && !isPossibleCrop(image)
        case (.rgb, 8, 32):
            return hasFourthComponent && [.orderDefault, .order32Big, .order32Little].contains(order)
        case (.rgb, 16, 48):
            return alpha == .none && order == .order16Little
        case (.rgb, 16, 64):
            return hasFourthComponent && order == .order16Little
        default:
            return false
        }
    }

    /// Whether an 8-bit indexed image can be a crop. Core Graphics enlarges a crop differently
    /// from a copy of its bytes, and an indexed one by far more than the few levels of the
    /// other layouts.
    ///
    /// CGImage has no property for it. A crop has no `utType`. A crop of an image in memory
    /// keeps that image's row bytes, so its rows are wider than its pixels unless it has the
    /// full width, and then a copy matches. A crop of an ImageIO image has rows of its own
    /// width, but so has a crop of that crop, where a crop of an image in memory would keep
    /// the row bytes.
    private static func isPossibleCrop(_ image: CGImage) -> Bool {
        guard image.utType == nil else { return false }
        let narrower = image.cropping(to: CGRect(x: 0, y: 0, width: image.width - 1, height: image.height))
        return image.bytesPerRow != image.width || narrower?.bytesPerRow != image.bytesPerRow
    }

    /// Whether the image has a mask or masking color, which its bytes do not include. CGImage
    /// has no property for it, but an image that has either cannot be masked again:
    /// `masking(_:)` returns nil. Any other reason for nil also counts as a mask here.
    private static func hasAttachedMask(_ image: CGImage) -> Bool {
        let context = CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )
        guard let mask = context?.makeImage() else { return true }
        return image.masking(mask) == nil
    }

    /// The image drawn once with the overlay's transform into a bitmap of the output's size
    /// and color space.
    private static func rasterized(
        _ image: CGImage, in rect: CGRect, isFlipped: Bool, for output: CGContext
    ) -> CGImage? {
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
        draw(image, in: rect, isFlipped: isFlipped, context: context)
        return context.makeImage()
    }

    /// The stencil's coverage at the output's size, as a stencil that `draw(in:)` paints with
    /// the overlay's fill color. Painting a translucent color here, outside the lock, would
    /// corrupt pixels beside other renders (ASKI-112), so this paints opaque black on white:
    /// a stencil sample of 0 is painted and one of 255 is not.
    private static func stencilCoverage(
        _ image: CGImage, in rect: CGRect, isFlipped: Bool, for output: CGContext
    ) -> CGImage? {
        guard
            let context = CGContext(
                data: nil,
                width: output.width,
                height: output.height,
                bitsPerComponent: 8,
                bytesPerRow: output.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else {
            return nil
        }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: output.width, height: output.height))
        context.concatenate(output.ctm)
        context.setFillColor(gray: 0, alpha: 1)
        draw(image, in: rect, isFlipped: isFlipped, context: context)
        guard let provider = context.makeImage()?.dataProvider else { return nil }
        return CGImage(
            maskWidth: output.width,
            height: output.height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: output.width,
            provider: provider,
            decode: nil,
            shouldInterpolate: false
        )
    }
}
