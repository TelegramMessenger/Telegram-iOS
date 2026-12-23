import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Limits for an image whose bytes come from someone else (an audio file's embedded cover, a remote thumbnail, an
/// image document): checked before anything is decoded, since a few kilobytes of PNG can describe a bitmap of
/// gigabytes.
///
/// ImageIO downsamples JPEG, non-interlaced and non-animated PNG and tiled HEIC while decoding them: measured ~1-60 MB to
/// a 288-720px thumbnail at 36-100M pixels and up to 65000px on a side, the most for a progressive JPEG. Any other
/// format may be decoded at full size first (an interlaced PNG ~4 bytes per pixel, a GIF, an animated PNG or a HEIC that
/// is not tiled ~6-8: 140, 277, 290 and 200 MB at 36M pixels), so it gets `untrustedImageMaxFullDecodePixelCount`. A
/// format or variant moves to the higher limits only once the variants a sender can choose have been measured.
///
/// An aspect-filled decode spans the image's whole long side at the target's short side, so filling keeps the long side
/// to `untrustedImageMaxSide`; a fitted decode is bounded on both sides by the target, so fitting allows panoramas and
/// large camera photos.
public let untrustedImageMaxSide: Int = 8192
public let untrustedImageMaxPixelCount: Int = 36_000_000
public let untrustedImageMaxFittedSide: Int = 65535
public let untrustedImageMaxFittedPixelCount: Int = 100_000_000
public let untrustedImageMaxFullDecodePixelCount: Int = 2048 * 2048

/// How far an aspect-filled image may extend past the target on its long side before the rest is cropped: covers up
/// to 4:1 keep their whole aspect-filled size, and the bitmap of an extreme aspect ratio stays bounded.
public let untrustedImageMaxAspectFillOverflow: CGFloat = 4.0

private func untrustedImageSource(_ data: Data) -> CGImageSource? {
    return CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
}

private func untrustedImageIsDownsampledWhileDecoding(source: CGImageSource, properties: [CFString: Any]) -> Bool {
    guard let type = CGImageSourceGetType(source) as String? else {
        return false
    }
    if type == UTType.jpeg.identifier {
        return true
    }
    if type == UTType.heic.identifier {
        // A tiled HEIC (a camera's, ImageIO's own) is decoded tile by tile; a single coded image reports its whole
        // size as the tile.
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        guard let tileWidth = (tiff[kCGImagePropertyTIFFTileWidth] as? NSNumber)?.intValue, let tileHeight = (tiff[kCGImagePropertyTIFFTileLength] as? NSNumber)?.intValue, tileWidth > 0, tileHeight > 0, tileWidth <= untrustedImageMaxSide, tileHeight <= untrustedImageMaxSide else {
            return false
        }
        return tileWidth * tileHeight <= untrustedImageMaxFullDecodePixelCount
    }
    if type == UTType.png.identifier {
        let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any] ?? [:]
        if ((png[kCGImagePropertyPNGInterlaceType] as? NSNumber)?.intValue ?? 0) != 0 {
            return false
        }
        // An animated PNG is decoded at full size even with a single frame, which only its acTL tells apart.
        if CGImageSourceGetCount(source) != 1 || png[kCGImagePropertyAPNGDelayTime] != nil || png[kCGImagePropertyAPNGUnclampedDelayTime] != nil {
            return false
        }
        let containerPng = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any])?[kCGImagePropertyPNGDictionary] as? [CFString: Any] ?? [:]
        return containerPng[kCGImagePropertyAPNGFrameInfoArray] == nil && containerPng[kCGImagePropertyAPNGLoopCount] == nil
    }
    return false
}

private struct UntrustedImageHeader {
    /// With the EXIF orientation applied.
    let pixelSize: CGSize
    let orientation: CGImagePropertyOrientation
}

private enum UntrustedImageUse {
    case filling
    case fitting
}

/// The image's pixel size and orientation, read from its header without decoding it; nil when unreadable or beyond the
/// limits for `use`.
private func untrustedImageHeader(source: CGImageSource, use: UntrustedImageUse = .filling) -> UntrustedImageHeader? {
    guard CGImageSourceGetCount(source) > 0, let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
        return nil
    }
    guard let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else {
        return nil
    }
    if width <= 0 || height <= 0 {
        return nil
    }
    let isDownsampled = untrustedImageIsDownsampledWhileDecoding(source: source, properties: properties)
    let maxSide = isDownsampled && use == .fitting ? untrustedImageMaxFittedSide : untrustedImageMaxSide
    if width > maxSide || height > maxSide {
        return nil
    }
    let maxPixelCount: Int
    if !isDownsampled {
        maxPixelCount = untrustedImageMaxFullDecodePixelCount
    } else if use == .fitting {
        maxPixelCount = untrustedImageMaxFittedPixelCount
    } else {
        maxPixelCount = untrustedImageMaxPixelCount
    }
    if width * height > maxPixelCount {
        return nil
    }
    let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber).flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
    switch orientation {
    case .left, .leftMirrored, .right, .rightMirrored:
        return UntrustedImageHeader(pixelSize: CGSize(width: CGFloat(height), height: CGFloat(width)), orientation: orientation)
    default:
        return UntrustedImageHeader(pixelSize: CGSize(width: CGFloat(width), height: CGFloat(height)), orientation: orientation)
    }
}

public func untrustedImagePixelSize(_ data: Data) -> CGSize? {
    guard let source = untrustedImageSource(data) else {
        return nil
    }
    return untrustedImageHeader(source: source)?.pixelSize
}

/// `image` (as stored) turned upright. ImageIO's own transform is not used for this: it also applies the pixel aspect
/// ratio of the image's DPI, which would decode a bitmap of a size the header check never saw.
private func untrustedImageApplyingOrientation(_ image: CGImage, orientation: CGImagePropertyOrientation) -> CGImage? {
    if orientation == .up {
        return image
    }
    let storedWidth = CGFloat(image.width)
    let storedHeight = CGFloat(image.height)
    let width: CGFloat
    let height: CGFloat
    switch orientation {
    case .left, .leftMirrored, .right, .rightMirrored:
        width = storedHeight
        height = storedWidth
    default:
        width = storedWidth
        height = storedHeight
    }
    // The image's own RGB space keeps a wide-gamut photo's colours; anything else, or an extended-range space that an
    // 8-bit context cannot use, is drawn in the device's.
    func makeContext(_ colorSpace: CGColorSpace) -> CGContext? {
        return CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    var imageContext: CGContext?
    if let imageColorSpace = image.colorSpace, imageColorSpace.model == .rgb, imageColorSpace.supportsOutput {
        imageContext = makeContext(imageColorSpace)
    }
    guard let context = imageContext ?? makeContext(deviceColorSpace) else {
        return nil
    }
    // In the context's y-up space, mapping the stored image's rect onto the upright one.
    var transform = CGAffineTransform.identity
    switch orientation {
    case .down, .downMirrored:
        transform = transform.translatedBy(x: width, y: height).rotated(by: CGFloat.pi)
    case .left, .leftMirrored:
        transform = transform.translatedBy(x: width, y: 0.0).rotated(by: CGFloat.pi / 2.0)
    case .right, .rightMirrored:
        transform = transform.translatedBy(x: 0.0, y: height).rotated(by: -CGFloat.pi / 2.0)
    default:
        break
    }
    switch orientation {
    case .upMirrored, .downMirrored:
        transform = transform.translatedBy(x: width, y: 0.0).scaledBy(x: -1.0, y: 1.0)
    case .leftMirrored, .rightMirrored:
        transform = transform.translatedBy(x: height, y: 0.0).scaledBy(x: -1.0, y: 1.0)
    default:
        break
    }
    context.concatenate(transform)
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0.0, y: 0.0, width: storedWidth, height: storedHeight))
    return context.makeImage()
}

private func decodeUntrustedImage(source: CGImageSource, header: UntrustedImageHeader, maxPixelSize: CGFloat) -> CGImage? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixelSize))
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        return nil
    }
    return untrustedImageApplyingOrientation(image, orientation: header.orientation)
}

private func decodeUntrustedImage(source: CGImageSource, header: UntrustedImageHeader, fillingPixelSize: CGSize?) -> CGImage? {
    let pixelSize = header.pixelSize
    var maxPixelSize = max(pixelSize.width, pixelSize.height)
    if let fillingPixelSize {
        if !(fillingPixelSize.width > 0.0 && fillingPixelSize.height > 0.0) {
            return nil
        }
        let scale = max(fillingPixelSize.width / pixelSize.width, fillingPixelSize.height / pixelSize.height)
        if scale < 1.0 {
            maxPixelSize = ceil(maxPixelSize * scale)
        }
    }
    return decodeUntrustedImage(source: source, header: header, maxPixelSize: maxPixelSize)
}

/// Decodes an untrusted image with its orientation applied, after checking its dimensions against the limits. With
/// `fillingPixelSize` the decode is downsampled to the smallest size that still aspect-fills it (never upscaled); an
/// empty one decodes nothing.
public func decodeUntrustedImage(_ data: Data, fillingPixelSize: CGSize?) -> CGImage? {
    guard let source = untrustedImageSource(data), let header = untrustedImageHeader(source: source) else {
        return nil
    }
    return decodeUntrustedImage(source: source, header: header, fillingPixelSize: fillingPixelSize)
}

/// Decodes an untrusted image with its orientation applied, downsampled to fit `fittingPixelSize` (never upscaled),
/// after checking its dimensions against the fitting limits; an empty size decodes nothing.
public func decodeUntrustedImage(_ data: Data, fittingPixelSize: CGSize) -> CGImage? {
    if !(fittingPixelSize.width > 0.0 && fittingPixelSize.height > 0.0) {
        return nil
    }
    guard let source = untrustedImageSource(data), let header = untrustedImageHeader(source: source, use: .fitting) else {
        return nil
    }
    let pixelSize = header.pixelSize
    var maxPixelSize = max(pixelSize.width, pixelSize.height)
    let scale = min(fittingPixelSize.width / pixelSize.width, fittingPixelSize.height / pixelSize.height)
    if scale < 1.0 {
        maxPixelSize = ceil(maxPixelSize * scale)
    }
    return decodeUntrustedImage(source: source, header: header, maxPixelSize: maxPixelSize)
}

/// An untrusted image aspect-filled into `size`, centered. The bitmap is the aspect-filled size, cropped to at most
/// `untrustedImageMaxAspectFillOverflow` times `size` on each side; nil when the image cannot be read or exceeds the
/// limits.
public func generateUntrustedImageAspectFilled(_ data: Data, size: CGSize, scale: CGFloat? = nil) -> UIImage? {
    if size.width <= 0.0 || size.height <= 0.0 {
        return nil
    }
    guard let source = untrustedImageSource(data), let header = untrustedImageHeader(source: source) else {
        return nil
    }
    let actualScale = scale ?? deviceScale
    let filledSize = header.pixelSize.aspectFilled(size)
    let outputSize = CGSize(
        width: max(1.0, min(filledSize.width, floor(size.width * untrustedImageMaxAspectFillOverflow))),
        height: max(1.0, min(filledSize.height, floor(size.height * untrustedImageMaxAspectFillOverflow)))
    )
    guard let image = decodeUntrustedImage(source: source, header: header, fillingPixelSize: CGSize(width: filledSize.width * actualScale, height: filledSize.height * actualScale)) else {
        return nil
    }
    return generateImage(outputSize, contextGenerator: { contextSize, context in
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(origin: CGPoint(x: floor((contextSize.width - filledSize.width) / 2.0), y: floor((contextSize.height - filledSize.height) / 2.0)), size: filledSize))
    }, scale: actualScale)
}
