import CoreGraphics

/// Copies a caller's `CGImage` into a bitmap Aski owns before Core Image reads it.
///
/// ASKI-115: Core Image reads a lazily decoded ImageIO image (JPEG confirmed) through
/// its own decode until about 256 such reads are alive in one process, then through a
/// different decode, so the same input rendered differently depending on process state.
/// A data-backed image did not switch in the ASKI-112 probes or in
/// `ImageIODecodeStabilityTests`.
///
/// The canonical decode is the one Core Graphics exposes through the image's data
/// provider (for an ImageIO image, its default decode). The converter reads the same
/// pixels, so the Core Image background and the glyph colors come from one decode.
/// The copy keeps the image's own layout: width, height, bits per component and per
/// pixel, row bytes, color space, bitmap info (alpha, byte order, float components),
/// decode array, interpolation and rendering intent.
internal enum OwnedBitmapImage {
    /// The image backed by a copy of its decoded bytes, or the image itself when it
    /// has no data provider or color space (an image mask) or the copy cannot be made.
    static func materialize(_ image: CGImage) -> CGImage {
        guard
            let colorSpace = image.colorSpace,
            let data = image.dataProvider?.data,
            let provider = CGDataProvider(data: data),
            let copy = CGImage(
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
        else {
            return image
        }
        return copy
    }
}
