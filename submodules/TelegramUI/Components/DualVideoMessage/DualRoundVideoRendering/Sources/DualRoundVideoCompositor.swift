import Foundation
import DualRoundVideoModel
import CoreImage
import CoreVideo
import Metal

/// Renders both camera feeds into one square round-video frame according to a `DualRoundVideoLayout`.
/// The very same image is shown on screen (live preview) and written into the file, so what the user sees
/// while recording is exactly what the recipient gets: glass lenses, jelly wobble, the sticker flip.
/// Everything outside the circles is transparent (the message keeps its shape when played with alpha).
///
/// Telegram counterpart: `CameraRoundVideoFilter` (renders round video frames + camera switch transition).
public final class DualRoundVideoCompositor {
    public let outputSide: Int
    public let context: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// One Core Image context for the whole app (preview, writer, every recording): its compiled kernels and
    /// caches are reused instead of being rebuilt for each message. CIContext is thread-safe.
    private static let sharedContext: CIContext = {
        var options: [CIContextOption: Any] = [.cacheIntermediates: false]
        #if os(macOS)
        // The tests on the Mac: a shrunk picture sampled bilinearly, as Core Image does on a phone by default (the
        // Mac's default, high-quality downsampling, shrinks under about 0.44 with a filter of its own). The direct
        // passes (`DualRoundVideoDirectRenderer`) sample as a phone does.
        options[.highQualityDownsample] = false
        #endif
        if let device = MTLCreateSystemDefaultDevice() {
            var metalOptions = options
            metalOptions[.workingColorSpace] = CGColorSpace(name: CGColorSpace.sRGB)!
            return CIContext(mtlDevice: device, options: metalOptions)
        }
        return CIContext(options: options)
    }()

    public init(outputSide: Int) {
        self.outputSide = outputSide
        self.context = Self.sharedContext
    }

    // MARK: Outputs

    /// Live preview: the same frame at screen resolution, straight into a drawable.
    public func render(images: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout, to texture: MTLTexture, commandBuffer: MTLCommandBuffer) {
        let side = CGFloat(texture.width)
        let image = Self.compose(images: images, layout: layout, side: side)
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: commandBuffer)
        destination.isFlipped = true
        destination.colorSpace = self.colorSpace
        destination.alphaMode = .premultiplied
        // The composite covers the whole frame (transparent outside the circles), so no separate clear pass.
        do {
            _ = try self.context.startTask(toRender: image, to: destination)
        } catch {
            NSLog("[Compositor] preview render failed: \(error)")
        }
    }

    /// The side-by-side file's frame (Core Image renders it into `pixelBuffer`, `geometry`'s size): the main side holds
    /// `layout.leftCamera`'s side picture, the secondary side the other camera's while the layout draws it, each at that
    /// camera's reach; white elsewhere. A camera off screen is never recorded, though a phone that runs both cameras
    /// gives its picture all the same: the file is what the server makes its thumbnails of, and what a client that does
    /// not read the layout shows whole.
    public func renderSides(images: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout, geometry: DualRoundVideoFrameGeometry, into pixelBuffer: CVPixelBuffer) {
        let frame = CGRect(x: 0.0, y: 0.0, width: CGFloat(geometry.width), height: CGFloat(geometry.height))
        var result = CIImage(color: .white).cropped(to: frame)
        let left = layout.leftCamera
        for (camera, side) in [(left, DualRoundVideoFrameSide.main), (left.other, DualRoundVideoFrameSide.secondary)] {
            guard camera == left || layout.drawsPicture(of: camera), let image = images[camera] ?? images[camera.other] else {
                continue
            }
            // The geometry is y down; Core Image is y up. Sides are square.
            let rect = geometry.rect(of: side)
            let picture = Self.sidePicture(image: image, reach: layout.pictureReach(of: camera), side: rect.width)
            result = picture
                .transformed(by: CGAffineTransform(translationX: rect.minX, y: frame.height - rect.maxY))
                .composited(over: result)
        }
        self.context.render(result.cropped(to: frame), to: pixelBuffer, bounds: frame, colorSpace: self.colorSpace)
    }

    // MARK: Composition

    /// The camera's picture as its side holds it: the compositor's fill of the item at `reach`, over the item's canvas
    /// square (the circle plus `canvasInset` each side), as a `side`×`side` image at the origin (Core Image, y up). The
    /// fill's edge is clamped as the glass disc clamps it, so the side is covered whatever the picture's aspect.
    public static func sidePicture(image: CIImage, reach: CGSize, side: CGFloat) -> CIImage {
        let canvas = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        let circle = DualRoundVideoLayout.square(in: canvas)
        return image
            .transformed(by: self.fillTransform(image.extent, rect: circle, reach: reach))
            .clampedToExtent()
            .cropped(to: canvas)
    }

    /// The frame drawn from side pictures (`sidePicture`) in place of the cameras' pictures: no fill, each side covers
    /// its item's canvas square.
    public static func compose(sides: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout, side: CGFloat) -> CIImage {
        return self.compose(pictures: sides, placement: .side, layout: layout, side: side)
    }

    public static func compose(images: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout, side: CGFloat) -> CIImage {
        return self.compose(pictures: images, placement: .fill, layout: layout, side: side)
    }

    /// How a picture is placed on its item: a camera's picture is filled into the item at the shape's reach; a side
    /// picture already is that fill over the item's canvas square.
    private enum Placement {
        case fill
        case side

        func transform(_ image: CIImage, rect: CGRect, reach: CGSize) -> CGAffineTransform {
            switch self {
            case .fill:
                return DualRoundVideoCompositor.fillTransform(image.extent, rect: rect, reach: reach)
            case .side:
                let canvas = DualRoundVideoLayout.canvas(around: rect)
                let extent = image.extent
                return CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
                    .concatenating(CGAffineTransform(scaleX: canvas.width / extent.width, y: canvas.height / extent.height))
                    .concatenating(CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
            }
        }
    }

    private static func compose(pictures images: [DualCameraPosition: CIImage], placement: Placement, layout: DualRoundVideoLayout, side: CGFloat) -> CIImage {
        let outputRect = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        var result = CIImage(color: .clear).cropped(to: outputRect)
        // Single-camera switch: the circle turns over like a flexible sticker; its back is the other camera.
        // (Without multi-cam the new camera's first frame can arrive mid-turn: until then both sides show
        // the last frame there is, so the sticker still turns instead of freezing.)
        if let flip = layout.stickerFlip, let oldImage = images[flip.oldFace] ?? images[flip.newFace], let newImage = images[flip.newFace] ?? images[flip.oldFace] {
            let rect = self.pixelRect(DualRoundVideoLayout.mainItem.frame, side: side)
            let reach = layout.shape.extent
            let oldDisc = self.glassDisc(image: oldImage, transform: placement.transform(oldImage, rect: rect, reach: reach), in: rect, alpha: 1.0, shape: layout.shape)
            let newDisc = self.glassDisc(image: newImage, transform: placement.transform(newImage, rect: rect, reach: reach), in: rect, alpha: 1.0, shape: layout.shape)
            // The layout's direction is y-down; Core Image is y-up.
            let direction = CGPoint(x: flip.direction.x, y: -flip.direction.y)
            // The sheet covers the whole shape (it may reach past the circle).
            if let flipped = StickerFlip.apply(old: oldDisc, new: newDisc, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2.0 * layout.shape.maxRadius, progress: flip.progress, direction: direction, extent: outputRect) {
                return flipped.cropped(to: outputRect)
            }
            return (flip.progress < 0.5 ? oldDisc : newDisc).cropped(to: outputRect)
        }

        let castShadow = layout.castShadow
        for camera in layout.orderedCameras {
            let item = layout[camera]
            guard item.alpha > 0.005, item.scale > 0.005, let image = images[camera] ?? images[camera.other] else {
                continue
            }
            // The smaller circle on top casts its shadow onto what lies under it: exactly the bigger one's shape
            // (its alpha, edge included) — where a star's valley leaves the circle empty the shadow stays off the
            // background, and where a point reaches past the circle the shadow goes on with it.
            if let castShadow, castShadow.from == item {
                result = Self.shadow(from: castShadow.from, strength: castShadow.strength, side: side)
                    .applyingFilter("CISourceAtopCompositing", parameters: [kCIInputBackgroundImageKey: result])
            }
            result = Self.render(image: image, placement: placement, item: item, side: side, shape: layout.shape).composited(over: result)
        }
        return result.cropped(to: outputRect)
    }

    /// Normalized (y-down) rect → Core Image pixels (y-up).
    /// The canvas is `side` pixels; the circle's square sits in its middle (`DualRoundVideoLayout.canvasInset`).
    static func pixelRect(_ frame: CGRect, side: CGFloat) -> CGRect {
        let square = side / DualRoundVideoLayout.canvasScale
        let margin = square * DualRoundVideoLayout.canvasInset
        return CGRect(x: margin + frame.minX * square, y: margin + (1.0 - frame.maxY) * square, width: frame.width * square, height: frame.height * square)
    }

    private static func render(image: CIImage, placement: Placement, item: DualRoundVideoItemLayout, side: CGFloat, shape: DualRoundVideoShapeProfile) -> CIImage {
        let rect = self.pixelRect(item.frame, side: side)
        // The big circle wears the shape; the PiP stays round; in between (a swap) it is taken on gradually.
        let itemShape = DualRoundVideoLayout.itemShape(scale: item.scale, shape: shape)
        var disc = self.glassDisc(image: image, transform: placement.transform(image, rect: rect, reach: itemShape.extent), in: rect, alpha: item.alpha, shape: itemShape)
        // Jelly: stretch along the top-right diagonal around the circle's center (bounding box unchanged).
        if item.stretch != 0.0 {
            let c = 1.0 / sqrt(1.0 + item.stretch * item.stretch)
            let jelly = CGAffineTransform(a: c, b: item.stretch * c, c: item.stretch * c, d: c, tx: 0.0, ty: 0.0)
            disc = disc
                .transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY))
                .transformed(by: jelly)
                .transformed(by: CGAffineTransform(translationX: rect.midX, y: rect.midY))
        }
        return disc
    }

    // MARK: Glass disc

    /// Aspect-fill of the whole shape (it may bulge past the circle).
    static func fillTransform(_ extent: CGRect, rect: CGRect, reach: CGSize) -> CGAffineTransform {
        let scale = max(rect.width * reach.width / extent.width, rect.height * reach.height / extent.height)
        return CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.midX - extent.width * scale / 2.0, y: rect.midY - extent.height * scale / 2.0))
    }

    /// Video under glass, clipped to the shape (see `GlassDisc`: thin rim refraction, crisp contour); the
    /// picture placed by `transform` (clamped, so the rim never samples past it).
    private static func glassDisc(image: CIImage, transform: CGAffineTransform, in rect: CGRect, alpha: CGFloat, shape: DualRoundVideoShapeProfile) -> CIImage {
        let fill = image.transformed(by: transform).clampedToExtent()
        if let glass = GlassDisc.apply(image: fill, rect: rect, alpha: alpha, shape: shape) {
            return glass
        }
        // Without Metal: just the circle.
        return fill.cropped(to: rect).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: rect),
            kCIInputMaskImageKey: self.circleMask(in: rect, alpha: alpha)
        ])
    }

    private static func radial(center: CIVector, from r0: CGFloat, to r1: CGFloat, inner: CIColor, outer: CIColor) -> CIImage {
        return CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": center,
            "inputRadius0": r0,
            "inputRadius1": r1,
            "inputColor0": inner,
            "inputColor1": outer
        ])?.outputImage ?? CIImage.empty()
    }

    private static func circleMask(in rect: CGRect, alpha: CGFloat) -> CIImage {
        let radius = rect.width / 2.0
        return self.radial(
            center: CIVector(x: rect.midX, y: rect.midY),
            from: max(0.0, radius - 1.0),
            to: radius,
            inner: CIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: alpha),
            outer: CIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0)
        ).cropped(to: rect)
    }

    /// Soft radial shadow of `upper` (the caller lays it onto what is under it).
    private static func shadow(from upper: DualRoundVideoItemLayout, strength: CGFloat, side: CGFloat) -> CIImage {
        let rect = self.pixelRect(upper.frame, side: side)
        let radius = rect.width / 2.0
        let center = CGPoint(x: rect.midX, y: rect.midY - rect.width * DualRoundVideoLayout.shadowOffset)
        let outer = radius * DualRoundVideoLayout.shadowOuterRadius
        return self.radial(
            center: CIVector(x: center.x, y: center.y),
            from: radius * DualRoundVideoLayout.shadowInnerRadius,
            to: outer,
            inner: CIColor(red: 0.0, green: 0.0, blue: 0.0, alpha: DualRoundVideoLayout.shadowOpacity * strength),
            outer: CIColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        ).cropped(to: CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2.0, height: outer * 2.0))
    }
}
