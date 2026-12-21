import CoreImage
import CoreVideo
import Foundation
import Metal
import DualRoundVideoModel

/// A camera's frame as the camera gave it, with the picture the compositor is given for it.
public struct DualRoundVideoCameraFrame {
    public let pixelBuffer: CVPixelBuffer
    /// The buffer's picture, turned as the camera's orientation says: what the compositor draws for this camera.
    public let image: CIImage
    /// From the buffer's picture (Core Image coordinates, y up) to `image`'s.
    public let orientation: CGAffineTransform

    public init(pixelBuffer: CVPixelBuffer, image: CIImage, orientation: CGAffineTransform) {
        self.pixelBuffer = pixelBuffer
        self.image = image
        self.orientation = orientation
    }
}

/// The live preview's usual frame, one camera's circle at rest, drawn in a single Metal pass straight from the camera's
/// buffer into the drawable. The compositor draws the same frame through Core Image in three (the picture scaled into a
/// copy, the glass on that copy, the glass into the drawable): on an iPhone XS 5.7 ms of the GPU a frame, against 0.75
/// here. Both run the same glass shader (`glassColor` in `GlassDiscShaders`), so the picture is the same; the tests hold
/// the two to within a few levels a channel, in every orientation and shape.
public final class DualRoundVideoDirectRenderer {
    private let device: MTLDevice
    private let textureCache: CVMetalTextureCache

    public init?(device: MTLDevice) {
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            return nil
        }
        self.device = device
        self.textureCache = cache
    }

    /// The camera whose circle this pass draws for `layout`, when the compositor would draw only that: no flip, a
    /// single circle and no jelly, from that camera's own picture as it came (`images` holds the frame's `image`, not
    /// a mask's or an effect's picture, nor the other camera's standing in).
    public static func camera(drawing layout: DualRoundVideoLayout, images: [DualCameraPosition: CIImage], frames: [DualCameraPosition: DualRoundVideoCameraFrame]) -> DualCameraPosition? {
        guard layout.stickerFlip == nil else {
            return nil
        }
        // As the compositor picks the circles it draws.
        let drawn = layout.orderedCameras.filter { camera in
            let item = layout[camera]
            return item.alpha > 0.005 && item.scale > 0.005
        }
        guard drawn.count == 1, let camera = drawn.first, layout[camera].stretch == 0.0 else {
            return nil
        }
        guard let frame = frames[camera], let image = images[camera], image === frame.image else {
            return nil
        }
        return camera
    }

    /// The file's sides this pass draws for `layout`: the main one with `layout.leftCamera`'s picture, the secondary one
    /// with the other camera's while the layout draws it (as `DualRoundVideoCompositor.renderSides` picks them), each
    /// from that camera's own picture as it came. Nil when a side's picture is anything else (a mask's, an effect's,
    /// the other camera's standing in, none): the compositor draws the frame then.
    public static func sides(of layout: DualRoundVideoLayout, images: [DualCameraPosition: CIImage], frames: [DualCameraPosition: DualRoundVideoCameraFrame]) -> [(camera: DualCameraPosition, side: DualRoundVideoFrameSide)]? {
        let left = layout.leftCamera
        var sides: [(camera: DualCameraPosition, side: DualRoundVideoFrameSide)] = [(left, .main)]
        if layout.drawsPicture(of: left.other) {
            sides.append((left.other, .secondary))
        }
        for (camera, _) in sides {
            guard let frame = frames[camera], let image = images[camera], image === frame.image else {
                return nil
            }
        }
        return sides
    }

    /// The file's frame of `layout` into `pixelBuffer` (`geometry`'s size) in one pass from the cameras' buffers, as
    /// `DualRoundVideoCompositor.renderSides` draws it through Core Image on a phone: white, each side its camera's
    /// picture at that camera's reach, sampled bilinearly at any scale, its edge carried on as Core Image clamps it.
    /// Waits until it is drawn (the writer takes the buffer next). False when it cannot (`sides(of:images:frames:)`, a
    /// buffer that isn't BGRA): the compositor draws the frame then.
    public func renderSides(frames: [DualCameraPosition: DualRoundVideoCameraFrame], images: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout, geometry: DualRoundVideoFrameGeometry, into pixelBuffer: CVPixelBuffer, queue: MTLCommandQueue) -> Bool {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA, CVPixelBufferGetWidth(pixelBuffer) == geometry.width, CVPixelBufferGetHeight(pixelBuffer) == geometry.height, let sides = Self.sides(of: layout, images: images, frames: frames) else {
            return false
        }
        var held: [CVMetalTexture] = []
        guard let target = self.texture(of: pixelBuffer, attributes: Self.renderTargetAttributes, holding: &held) else {
            return false
        }
        let height = CGFloat(geometry.height)
        var draws: [GlassDiscRenderer.SideDraw] = []
        for (camera, side) in sides {
            guard let frame = frames[camera], CVPixelBufferGetPixelFormatType(frame.pixelBuffer) == kCVPixelFormatType_32BGRA, let source = self.texture(of: frame.pixelBuffer, attributes: Self.shaderReadAttributes, holding: &held) else {
                return false
            }
            let rect = geometry.rect(of: side)
            // As `DualRoundVideoCompositor.sidePicture`: the picture filled into the circle of the side's canvas square
            // (Core Image's coordinates, y up).
            let canvas = CGRect(x: 0.0, y: 0.0, width: rect.width, height: rect.height)
            let fill = DualRoundVideoCompositor.fillTransform(frame.image.extent, rect: DualRoundVideoLayout.square(in: canvas), reach: layout.pictureReach(of: camera))
            let toTexture = CGAffineTransform(a: 1.0 / CGFloat(source.width), b: 0.0, c: 0.0, d: -1.0 / CGFloat(source.height), tx: 0.0, ty: 1.0)
            // A pixel of the frame (rows from the top) → Core Image's coordinates (y up) → the side's picture's → the
            // turned picture's (the fill, undone) → the buffer's picture's → its texture coordinates.
            let sideToTexture = fill.inverted().concatenating(frame.orientation.inverted()).concatenating(toTexture)
            let map = CGAffineTransform(a: 1.0, b: 0.0, c: 0.0, d: -1.0, tx: 0.0, ty: height)
                .concatenating(CGAffineTransform(translationX: -rect.minX, y: -(height - rect.maxY)))
                .concatenating(sideToTexture)
            let box = Self.clampBox(of: frame.image.extent.applying(fill), toTexture: sideToTexture, width: source.width, height: source.height)
            let scissor = MTLScissorRect(x: Int(rect.minX.rounded()), y: Int(rect.minY.rounded()), width: Int(rect.width.rounded()), height: Int(rect.height.rounded()))
            draws.append(GlassDiscRenderer.SideDraw(source: source, map: GlassDirectMap(map), box: box, scissor: scissor))
        }
        guard let commandBuffer = queue.makeCommandBuffer() else {
            return false
        }
        do {
            try GlassDiscRenderer.renderer(for: self.device).encodeSides(commandBuffer: commandBuffer, target: target, sides: draws)
        } catch {
            return false
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        withExtendedLifetime(held) {}
        CVMetalTextureCacheFlush(self.textureCache, 0)
        return commandBuffer.status == .completed
    }

    /// Where Core Image samples a filled picture (`extent`, in the side's coordinates) that it carries on past its edge
    /// (`clampedToExtent()`), in texture coordinates (least x and y, largest): the extent rounded out to whole pixels of
    /// the side, then in by half a pixel of the picture. Its edge pixels fade towards clear where an edge falls between
    /// two pixels of the side, as Core Image's do (measured on the Mac, high-quality downsampling off as on a phone).
    static func clampBox(of extent: CGRect, toTexture: CGAffineTransform, width: Int, height: Int) -> SIMD4<Float> {
        let rounded = CGRect(x: extent.minX.rounded(.down), y: extent.minY.rounded(.down), width: 0.0, height: 0.0).union(CGRect(x: extent.maxX.rounded(.up), y: extent.maxY.rounded(.up), width: 0.0, height: 0.0))
        let box = rounded.applying(toTexture)
        let halfX = 0.5 / CGFloat(width)
        let halfY = 0.5 / CGFloat(height)
        return SIMD4(Float(box.minX + halfX), Float(box.minY + halfY), Float(box.maxX - halfX), Float(box.maxY - halfY))
    }

    /// The texture cache's attributes for a texture drawn into, and for one read: built once (the file's frame asks for
    /// three textures 32 times a second, and a dictionary built and bridged for each was a few ms a second).
    private static let renderTargetAttributes = [kCVMetalTextureUsage as String: NSNumber(value: MTLTextureUsage.renderTarget.rawValue)] as CFDictionary
    private static let shaderReadAttributes = [kCVMetalTextureUsage as String: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)] as CFDictionary

    /// `pixelBuffer`'s BGRA picture as a texture of the cache (`attributes`: its use), held in `held` while the GPU uses
    /// it.
    private func texture(of pixelBuffer: CVPixelBuffer, attributes: CFDictionary, holding held: inout [CVMetalTexture]) -> MTLTexture? {
        var textureRef: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, self.textureCache, pixelBuffer, attributes, .bgra8Unorm, CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer), 0, &textureRef) == kCVReturnSuccess, let textureRef, let texture = CVMetalTextureGetTexture(textureRef) else {
            return nil
        }
        held.append(textureRef)
        return texture
    }

    /// Draws `camera`'s circle of `layout` from `frame` into the whole of `texture` (cleared around it), as the
    /// compositor draws it. False, with nothing encoded, when it cannot (a buffer that isn't BGRA, a circle too small
    /// for the glass): the compositor draws the frame then.
    public func render(frame: DualRoundVideoCameraFrame, layout: DualRoundVideoLayout, camera: DualCameraPosition, to texture: MTLTexture, commandBuffer: MTLCommandBuffer) -> Bool {
        let pixelBuffer = frame.pixelBuffer
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            return false
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let item = layout[camera]
        let rect = DualRoundVideoCompositor.pixelRect(item.frame, side: CGFloat(texture.width))
        let radius = rect.width / 2.0
        // (As `GlassDisc.apply`, which leaves a smaller circle to the compositor's plain disc.)
        guard radius > 1.0, width > 0, height > 0 else {
            return false
        }
        var textureRef: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, self.textureCache, pixelBuffer, nil, .bgra8Unorm, width, height, 0, &textureRef) == kCVReturnSuccess, let textureRef, let source = CVMetalTextureGetTexture(textureRef) else {
            return false
        }
        let shape = DualRoundVideoLayout.itemShape(scale: item.scale, shape: layout.shape)
        let reach = shape.extent
        // A point of the target (Core Image coordinates) → the turned picture's (the compositor's fill, undone) → the
        // buffer's picture's → its texture coordinates (rows from the top).
        let fill = DualRoundVideoCompositor.fillTransform(frame.image.extent, rect: rect, reach: reach)
        let toTexture = CGAffineTransform(a: 1.0 / CGFloat(width), b: 0.0, c: 0.0, d: -1.0 / CGFloat(height), tx: 0.0, ty: 1.0)
        let map = fill.inverted().concatenating(frame.orientation.inverted()).concatenating(toTexture)
        // What the glass covers (as `GlassDisc.apply`'s extent), in the target's pixels (rows from the top).
        let bounds = rect.insetBy(dx: -radius * (reach.width - 1.0) - 1.0, dy: -radius * (reach.height - 1.0) - 1.0)
        let targetHeight = CGFloat(texture.height)
        let minX = max(0, Int(floor(bounds.minX)))
        let maxX = min(texture.width, Int(ceil(bounds.maxX)))
        let minY = max(0, Int(floor(targetHeight - bounds.maxY)))
        let maxY = min(texture.height, Int(ceil(targetHeight - bounds.minY)))
        let scissor = MTLScissorRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
        let plain = GlassDisc.plainRegion(radius: radius, shape: shape)
        do {
            try GlassDiscRenderer.renderer(for: self.device).encodeDirect(
                commandBuffer: commandBuffer,
                target: texture,
                source: source,
                map: GlassDirectMap(map),
                scissor: scissor,
                center: SIMD2(Float(rect.midX), Float(rect.midY)),
                radius: Float(radius),
                band: Float(radius * GlassDisc.band),
                depth: Float(radius * GlassDisc.band * GlassDisc.depth),
                contour: Float(GlassDisc.contour(radius: radius)),
                alpha: Float(item.alpha),
                inside: Float(plain.inside),
                outside: Float(plain.outside),
                shape: shape.radii.withUnsafeBufferPointer { Data(buffer: $0) }
            )
        } catch {
            return false
        }
        // The buffer's texture stays until the GPU is through with it; the cache lets go of the ones no frame holds.
        commandBuffer.addCompletedHandler { _ in
            withExtendedLifetime(textureRef) {}
        }
        CVMetalTextureCacheFlush(self.textureCache, 0)
        return true
    }
}
