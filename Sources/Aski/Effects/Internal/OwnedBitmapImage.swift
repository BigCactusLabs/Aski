import CoreGraphics

/// Copies a caller's ImageIO-backed `CGImage` into a bitmap Aski owns before Core Image
/// reads it.
///
/// ASKI-115: Core Image reads a lazily decoded ImageIO image (JPEG, and HEIC at the
/// corpus size) through its own decode until about 256 such reads are alive in one
/// process, then through a different decode, so the same input rendered differently
/// depending on process state. Images ImageIO did not create (bitmap-context images,
/// data-provider images, thumbnails, crops) did not switch in the ASKI-112 and ASKI-115
/// probes and are returned as they are, so Core Image keeps reading them directly.
///
/// An image counts as ImageIO-backed when `utType` is non-nil. The canonical decode for
/// such an image is the one Core Graphics exposes through its data provider (ImageIO's
/// default decode), which the converter also reads, so the Core Image background and the
/// glyph colors come from one decode. The copy keeps the image's own layout: width,
/// height, bits per component and per pixel, row bytes, color space, bitmap info (alpha,
/// byte order, float components), decode array, interpolation, rendering intent, content
/// headroom and tone-mapping flag.
///
/// The data provider holds only the color samples, so a mask attached with
/// `masking(_:)` or `copy(maskingColorComponents:)` would be lost. CGImage reports no
/// attached mask, so the copy is used only when Core Graphics draws the same coverage
/// for it as for the original; otherwise the original is returned. Masked ImageIO images
/// did not switch decodes in the probes. The check draws the original into an alpha-only
/// bitmap of one byte per pixel, and draws the copy too only when the original is not
/// fully covered.
internal enum OwnedBitmapImage {
    /// The image backed by a copy of its decoded bytes when it is ImageIO-backed and the
    /// copy keeps its headroom and coverage; otherwise the image itself.
    static func materialize(_ image: CGImage) -> CGImage {
        guard
            image.utType != nil,
            let copy = providerCopy(of: image),
            copy.contentHeadroom == image.contentHeadroom,
            copy.shouldToneMap == image.shouldToneMap,
            drawsSameCoverage(image, copy)
        else {
            return image
        }
        return copy
    }

    /// The image's own layout over a copy of the bytes its data provider returns, without
    /// any attached mask; nil when Core Graphics exposes no bytes or no color space.
    static func providerCopy(of image: CGImage) -> CGImage? {
        guard
            let colorSpace = image.colorSpace,
            let data = image.dataProvider?.data,
            let provider = CGDataProvider(data: data)
        else {
            return nil
        }
        let plain = CGImage(
            width: image.width,
            height: image.height,
            bitsPerComponent: image.bitsPerComponent,
            bitsPerPixel: image.bitsPerPixel,
            bytesPerRow: image.bytesPerRow,
            space: colorSpace,
            bitmapInfo: image.bitmapInfo,
            provider: provider,
            decode: image.decode,
            shouldInterpolate: image.shouldInterpolate,
            intent: image.renderingIntent
        )
        if let plain, plain.contentHeadroom == image.contentHeadroom, plain.shouldToneMap == image.shouldToneMap {
            return plain
        }
        // The plain initializer derives headroom from the color space, so an HDR decode
        // (for example a gain-map JPEG read with kCGImageSourceDecodeToHDR) needs its own.
        return CGImage(
            headroom: image.contentHeadroom,
            width: image.width,
            height: image.height,
            bitsPerComponent: image.bitsPerComponent,
            bitsPerPixel: image.bitsPerPixel,
            bytesPerRow: image.bytesPerRow,
            space: colorSpace,
            bitmapInfo: image.bitmapInfo,
            provider: provider,
            decode: image.decode,
            shouldInterpolate: image.shouldInterpolate,
            intent: image.renderingIntent
        )
    }

    /// Whether Core Graphics draws the same coverage for both images. The copy has no mask,
    /// so when the original draws at full coverage everywhere (an opaque image with no
    /// mask, the usual JPEG) the copy is not drawn.
    private static func drawsSameCoverage(_ image: CGImage, _ copy: CGImage) -> Bool {
        guard let drawn = coverageContext(of: image), let base = drawn.data else { return false }
        let rowBytes = drawn.bytesPerRow
        let rows = image.height
        let opaqueRow = [UInt8](repeating: 255, count: image.width)
        if (0..<rows).allSatisfy({ memcmp(base + $0 * rowBytes, opaqueRow, image.width) == 0 }) {
            return true
        }
        guard let copied = coverageContext(of: copy), let copyBase = copied.data, copied.bytesPerRow == rowBytes else {
            return false
        }
        return memcmp(base, copyBase, rowBytes * rows) == 0
    }

    /// The coverage Core Graphics draws for the image, one byte per pixel.
    private static func coverageContext(of image: CGImage) -> CGContext? {
        guard
            image.width > 0, image.height > 0,
            let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            )
        else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }
}
