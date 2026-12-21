import XCTest
import CoreGraphics
import CoreImage
import CoreVideo
import ImageIO
import Metal
import DualRoundVideoModel
@testable import DualRoundVideoRendering

/// The live preview draws one camera's circle at rest in a single pass straight from the camera's buffer
/// (`DualRoundVideoDirectRenderer`); the compositor draws it through Core Image in three. Both must show the same picture.
final class DualRoundVideoDirectRendererTests: XCTestCase {
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let side = 240
    private static let orientations: [CGImagePropertyOrientation] = [.up, .upMirrored, .down, .downMirrored, .left, .leftMirrored, .right, .rightMirrored]

    private enum Pattern {
        /// A camera's picture: slow gradients, different along each axis, so a turned or mirrored picture shows.
        case smooth
        /// A pattern steep enough that a pixel sampled a little off shows.
        case steep
    }

    /// A BGRA buffer as a camera gives it: wider than tall, backed by an IOSurface.
    private func buffer(width: Int = 128, height: Int = 96, pattern: Pattern, format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, attributes as CFDictionary, &buffer), kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        guard format == kCVPixelFormatType_32BGRA else {
            return pixelBuffer
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        let row = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer)).assumingMemoryBound(to: UInt8.self)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let i = y * row + x * 4
                let fx = Double(x) / Double(width - 1)
                let fy = Double(y) / Double(height - 1)
                switch pattern {
                case .smooth:
                    bytes[i] = UInt8((40.0 + 180.0 * fx).rounded())
                    bytes[i + 1] = UInt8((30.0 + 200.0 * fy * fy).rounded())
                    bytes[i + 2] = UInt8((127.5 + 100.0 * sin(3.0 * fx + 1.7 * fy)).rounded())
                case .steep:
                    bytes[i] = UInt8((127.5 + 127.0 * sin(Double(x) / 3.0)).rounded())
                    bytes[i + 1] = UInt8((127.5 + 127.0 * sin(Double(y) / 2.0)).rounded())
                    bytes[i + 2] = UInt8((127.5 + 127.0 * cos(Double(x + 2 * y) / 5.0)).rounded())
                }
                bytes[i + 3] = 255
            }
        }
        return pixelBuffer
    }

    /// The camera's frame as the pipeline keeps it: the buffer, its picture turned as the camera's orientation says.
    private func frame(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> DualRoundVideoCameraFrame {
        let picture = CIImage(cvPixelBuffer: pixelBuffer, options: [.colorSpace: self.sRGB])
        return DualRoundVideoCameraFrame(pixelBuffer: pixelBuffer, image: picture.oriented(orientation), orientation: picture.orientationTransform(for: orientation))
    }

    /// A drawable-like target, filled with junk the pass must clear.
    private func target(_ device: MTLDevice) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: self.side, height: self.side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let junk = [UInt8](repeating: 0x7f, count: self.side * self.side * 4)
        texture.replace(region: MTLRegionMake2D(0, 0, self.side, self.side), mipmapLevel: 0, withBytes: junk, bytesPerRow: self.side * 4)
        return texture
    }

    private func bytes(of texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: self.side * self.side * 4)
        texture.getBytes(&bytes, bytesPerRow: self.side * 4, from: MTLRegionMake2D(0, 0, self.side, self.side), mipmapLevel: 0)
        return bytes
    }

    /// One camera's circle at rest (the other hidden), changed by `change`.
    private func single(_ camera: DualCameraPosition, shape: DualRoundVideoShape, change: (inout DualRoundVideoItemLayout) -> Void = { _ in }) -> DualRoundVideoLayout {
        var layout = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: camera, isDualEnabled: false))
        layout.shape = shape.profile
        if camera == .front {
            change(&layout.front)
        } else {
            change(&layout.back)
        }
        return layout
    }

    private struct Comparison {
        /// The largest difference of a channel, over every pixel but `edge`'s.
        var largest = 0
        /// Pixels of the outline where the compositor's picture ends (the fill makes the picture exactly as large as
        /// the shape's bounding box): Core Image blends that edge with the clear past it, so its outline is a little
        /// more transparent there. The direct pass keeps the outline's own coverage, in the same colour.
        var edge = 0
        /// Any other pixel that differs by more than 3, described.
        var wrong: [String] = []
    }

    /// Both drawings of `frame` with `layout`, compared over the pixels `counts` keeps (x, y from the top-left).
    private func compare(frame: DualRoundVideoCameraFrame, layout: DualRoundVideoLayout, camera: DualCameraPosition, counts: (Int, Int) -> Bool = { _, _ in true }) throws -> Comparison {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let compositor = DualRoundVideoCompositor(outputSide: self.side)
        let expected = try self.target(device)
        let composited = try XCTUnwrap(queue.makeCommandBuffer())
        compositor.render(images: [camera: frame.image], layout: layout, to: expected, commandBuffer: composited)
        composited.commit()
        composited.waitUntilCompleted()

        let renderer = try XCTUnwrap(DualRoundVideoDirectRenderer(device: device))
        let drawn = try self.target(device)
        let direct = try XCTUnwrap(queue.makeCommandBuffer())
        XCTAssertTrue(renderer.render(frame: frame, layout: layout, camera: camera, to: drawn, commandBuffer: direct))
        direct.commit()
        direct.waitUntilCompleted()

        let a = self.bytes(of: expected)
        let b = self.bytes(of: drawn)
        let opaque = Int((layout[camera].alpha * 255.0).rounded())
        var comparison = Comparison()
        for y in 0 ..< self.side {
            for x in 0 ..< self.side where counts(x, y) {
                let i = (y * self.side + x) * 4
                let difference = (0 ..< 4).map { abs(Int(a[i + $0]) - Int(b[i + $0])) }.max() ?? 0
                if difference <= 3 {
                    comparison.largest = max(comparison.largest, difference)
                    continue
                }
                // (BGRA, premultiplied.) The same colour once its alpha is divided out, to within 4 levels and the
                // rounding of the premultiplied values: a level each, which a small alpha magnifies.
                let alphaA = Int(a[i + 3])
                let alphaB = Int(b[i + 3])
                let sameColor = (0 ..< 3).allSatisfy { c in
                    abs(Int(b[i + c]) * alphaA - Int(a[i + c]) * alphaB) * 255 <= 4 * alphaA * alphaB + 255 * (alphaA + alphaB)
                }
                if alphaA < opaque - 3, alphaB > alphaA, sameColor {
                    comparison.edge += 1
                } else {
                    comparison.largest = max(comparison.largest, difference)
                    comparison.wrong.append("(\(x), \(y)): compositor \(a[i ..< i + 4].map { Int($0) }), direct \(b[i ..< i + 4].map { Int($0) })")
                }
            }
        }
        return comparison
    }

    /// The whole frame, rim and outline included, for a camera's picture: every orientation (mirrored too), every shape,
    /// a faded circle and a smaller one off the pixel grid. Alike to within 3 levels a channel, but where the outline
    /// meets the picture's edge (`Comparison.edge`).
    func testTheDirectPassDrawsWhatTheCompositorDraws() throws {
        let pixelBuffer = try self.buffer(pattern: .smooth)
        let changes: [(name: String, camera: DualCameraPosition, change: (inout DualRoundVideoItemLayout) -> Void)] = [
            ("at rest", .front, { _ in }),
            ("faded", .back, { $0.alpha = 0.55 }),
            ("smaller, off the grid", .front, { $0.center = CGPoint(x: 0.47, y: 0.531); $0.scale = 0.62 })
        ]
        for orientation in Self.orientations {
            let frame = self.frame(pixelBuffer, orientation: orientation)
            for shape in DualRoundVideoShape.allCases {
                for (name, camera, change) in changes {
                    let comparison = try self.compare(frame: frame, layout: self.single(camera, shape: shape, change: change), camera: camera)
                    let label = "orientation \(orientation.rawValue), \(shape), \(name)"
                    XCTAssertLessThanOrEqual(comparison.largest, 3, label)
                    XCTAssertEqual(comparison.wrong, [], label)
                    // A few pixels where the outline meets the picture's edge, not a ring.
                    XCTAssertLessThan(comparison.edge, self.side / 2, label)
                }
            }
        }
    }

    /// Inside the outline, where the glass shows the picture as it is, the picture's finest detail comes out as the
    /// compositor draws it: a pixel sampled off by even a fraction (a turn or mirror got wrong, half a pixel's shift)
    /// differs by far more.
    func testThePictureInsideTheOutlineIsSampledWhereTheCompositorSamplesIt() throws {
        let pixelBuffer = try self.buffer(pattern: .steep)
        for orientation in Self.orientations {
            let frame = self.frame(pixelBuffer, orientation: orientation)
            let layout = self.single(.front, shape: .circle)
            let rect = DualRoundVideoCompositor.pixelRect(DualRoundVideoLayout.mainItem.frame, side: CGFloat(self.side))
            let inside = GlassDisc.plainRegion(radius: rect.width / 2.0, shape: DualRoundVideoShape.circle.profile).inside - 1.0
            let center = CGPoint(x: rect.midX, y: CGFloat(self.side) - rect.midY)
            let comparison = try self.compare(frame: frame, layout: layout, camera: .front) { x, y in
                return hypot(CGFloat(x) + 0.5 - center.x, CGFloat(y) + 0.5 - center.y) < inside
            }
            XCTAssertLessThanOrEqual(comparison.largest, 2, "orientation \(orientation.rawValue)")
            XCTAssertEqual(comparison.edge, 0, "orientation \(orientation.rawValue)")
        }
    }

    func testABufferItCannotReadIsLeftToTheCompositor() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let renderer = try XCTUnwrap(DualRoundVideoDirectRenderer(device: device))
        let pixelBuffer = try self.buffer(pattern: .smooth, format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
        XCTAssertFalse(renderer.render(frame: self.frame(pixelBuffer, orientation: .right), layout: self.single(.front, shape: .circle), camera: .front, to: try self.target(device), commandBuffer: commandBuffer))
    }

    // MARK: When it draws

    func testItDrawsOneCameraAtRestFromThatCamerasOwnPicture() throws {
        let frame = self.frame(try self.buffer(pattern: .smooth), orientation: .right)
        let layout = self.single(.front, shape: .heart)
        XCTAssertEqual(DualRoundVideoDirectRenderer.camera(drawing: layout, images: [.front: frame.image], frames: [.front: frame]), .front)
        let faded = self.single(.back, shape: .circle) { $0.alpha = 0.4 }
        XCTAssertEqual(DualRoundVideoDirectRenderer.camera(drawing: faded, images: [.back: frame.image], frames: [.back: frame]), .back)
    }

    func testAPictureTheCameraDidNotGiveAsItIsGoesToTheCompositor() throws {
        let frame = self.frame(try self.buffer(pattern: .smooth), orientation: .right)
        let layout = self.single(.front, shape: .circle)
        // A mask or an effect drew over it: another picture than the frame's.
        let masked = frame.image.applyingFilter("CIColorInvert")
        XCTAssertNil(DualRoundVideoDirectRenderer.camera(drawing: layout, images: [.front: masked], frames: [.front: frame]))
        // No frame of that camera as it came.
        XCTAssertNil(DualRoundVideoDirectRenderer.camera(drawing: layout, images: [.front: frame.image], frames: [:]))
        // The compositor stands the other camera's picture in for a camera with none.
        XCTAssertNil(DualRoundVideoDirectRenderer.camera(drawing: layout, images: [.back: frame.image], frames: [.back: frame]))
    }

    func testTwoCirclesAFlipOrJellyGoToTheCompositor() throws {
        let frame = self.frame(try self.buffer(pattern: .smooth), orientation: .right)
        let images: [DualCameraPosition: CIImage] = [.front: frame.image, .back: frame.image]
        let frames: [DualCameraPosition: DualRoundVideoCameraFrame] = [.front: frame, .back: frame]
        let dual = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: true))
        XCTAssertNil(DualRoundVideoDirectRenderer.camera(drawing: dual, images: images, frames: frames))
        var flipping = self.single(.front, shape: .circle)
        flipping.stickerFlip = DualRoundVideoStickerFlip(oldFace: .front, newFace: .back, progress: 0.3, direction: DualRoundVideoStickerFlip.defaultDirection)
        XCTAssertNil(DualRoundVideoDirectRenderer.camera(drawing: flipping, images: images, frames: frames))
        XCTAssertNil(DualRoundVideoDirectRenderer.camera(drawing: self.single(.front, shape: .circle) { $0.stretch = 0.04 }, images: images, frames: frames))
        XCTAssertNil(DualRoundVideoDirectRenderer.camera(drawing: self.single(.front, shape: .circle) { $0.alpha = 0.0 }, images: images, frames: frames))
    }
}
