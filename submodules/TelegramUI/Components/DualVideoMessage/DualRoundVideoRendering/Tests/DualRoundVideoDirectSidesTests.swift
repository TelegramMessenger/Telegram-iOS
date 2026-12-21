import XCTest
import Accelerate
import CoreGraphics
import CoreImage
import CoreVideo
import ImageIO
import Metal
import DualRoundVideoModel
@testable import DualRoundVideoRendering

/// The file's frame, each side its camera's picture on white, is drawn in one Metal pass straight from the cameras'
/// buffers (`DualRoundVideoDirectRenderer.renderSides`); the compositor draws it through Core Image
/// (`DualRoundVideoCompositor.renderSides`). The file is what the recipient gets: both must write the same frame.
final class DualRoundVideoDirectSidesTests: XCTestCase {
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let geometry = DualRoundVideoFrameGeometry.standard
    private static let orientations: [CGImagePropertyOrientation] = [.up, .upMirrored, .down, .downMirrored, .left, .leftMirrored, .right, .rightMirrored]

    private enum Pattern {
        /// A camera's picture: slow gradients, different along each axis, so a turned or mirrored picture shows.
        case smooth
        /// Steep enough that a pixel sampled a little off, or an edge clamped elsewhere, shows.
        case steep
    }

    /// A BGRA buffer as a camera gives it, backed by an IOSurface.
    private func cameraBuffer(width: Int, height: Int, pattern: Pattern, format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        let pixelBuffer = try self.buffer(width: width, height: height, format: format)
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

    /// As the writer's pool makes them: BGRA, backed by an IOSurface (`RoundVideoWriter`), filled with junk the pass
    /// must cover.
    private func buffer(width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, attributes as CFDictionary, &buffer), kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        if format == kCVPixelFormatType_32BGRA {
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            memset(CVPixelBufferGetBaseAddress(pixelBuffer), 0x7f, CVPixelBufferGetBytesPerRow(pixelBuffer) * height)
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        }
        return pixelBuffer
    }

    /// The camera's frame as the pipeline keeps it: the buffer, its picture turned as the camera's orientation says.
    private func frame(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> DualRoundVideoCameraFrame {
        let picture = CIImage(cvPixelBuffer: pixelBuffer, options: [.colorSpace: self.sRGB])
        return DualRoundVideoCameraFrame(pixelBuffer: pixelBuffer, image: picture.oriented(orientation), orientation: picture.orientationTransform(for: orientation))
    }

    /// The largest difference of two byte arrays of one length and its index (vDSP: the loop at -Onone took minutes).
    private func largestDifference(_ a: [UInt8], _ b: [UInt8]) -> (value: Int, index: Int) {
        let count = min(a.count, b.count)
        guard count > 0 else {
            return (0, 0)
        }
        var x = [Float](repeating: 0.0, count: count)
        var y = [Float](repeating: 0.0, count: count)
        vDSP_vfltu8(a, 1, &x, 1, vDSP_Length(count))
        vDSP_vfltu8(b, 1, &y, 1, vDSP_Length(count))
        var difference = [Float](repeating: 0.0, count: count)
        vDSP_vsub(y, 1, x, 1, &difference, 1, vDSP_Length(count))
        var largest: Float = 0.0
        var index: vDSP_Length = 0
        vDSP_maxmgvi(difference, 1, &largest, &index, vDSP_Length(count))
        return (Int(largest), Int(index))
    }

    private func bytes(of pixelBuffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let row = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?.assumingMemoryBound(to: UInt8.self) else {
            return []
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(width * height * 4)
        for y in 0 ..< height {
            bytes.append(contentsOf: UnsafeBufferPointer(start: base + y * row, count: width * 4))
        }
        return bytes
    }

    private func single(_ camera: DualCameraPosition, shape: DualRoundVideoShape) -> DualRoundVideoLayout {
        var layout = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: camera, isDualEnabled: false))
        layout.shape = shape.profile
        return layout
    }

    private func dual(_ camera: DualCameraPosition, shape: DualRoundVideoShape) -> DualRoundVideoLayout {
        var layout = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: camera, isDualEnabled: true))
        layout.shape = shape.profile
        return layout
    }

    private func flip(shape: DualRoundVideoShape) -> DualRoundVideoLayout {
        var layout = self.single(.front, shape: shape)
        layout.stickerFlip = DualRoundVideoStickerFlip(oldFace: .front, newFace: .back, progress: 0.4, direction: DualRoundVideoStickerFlip.defaultDirection)
        return layout
    }

    /// The compositor's file frame and the direct pass's, for `frames` (each camera's picture the frame's own).
    private func drawBoth(frames: [DualCameraPosition: DualRoundVideoCameraFrame], layout: DualRoundVideoLayout) throws -> (expected: CVPixelBuffer, drawn: CVPixelBuffer, isDrawn: Bool) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let images = frames.mapValues { $0.image }
        let expected = try self.buffer(width: self.geometry.width, height: self.geometry.height)
        DualRoundVideoCompositor(outputSide: 576).renderSides(images: images, layout: layout, geometry: self.geometry, into: expected)
        let renderer = try XCTUnwrap(DualRoundVideoDirectRenderer(device: device))
        let drawn = try self.buffer(width: self.geometry.width, height: self.geometry.height)
        let isDrawn = renderer.renderSides(frames: frames, images: images, layout: layout, geometry: self.geometry, into: drawn, queue: queue)
        return (expected, drawn, isDrawn)
    }

    /// Every orientation (mirrored too), one camera, both, a flip half way, a circle and a shape that reaches past it, a
    /// picture enlarged and four shrunk as the cameras' are (720p, 4:3 and the XS's front camera into a 576 side, and
    /// to about a quarter on the small side): the same frame, within a level a channel, the margins too (where the
    /// picture's edge falls between two pixels, Core Image fades it towards clear before carrying it on).
    /// The compositor's context shrinks bilinearly, as on a phone (`DualRoundVideoCompositor.sharedContext`).
    func testTheDirectSidesAreTheCompositorsSides() throws {
        let sources: [(name: String, width: Int, height: Int, pattern: Pattern)] = [
            ("small steep", 128, 96, .steep),
            ("720p", 1280, 720, .smooth),
            ("720p steep", 1280, 720, .steep),
            ("4:3 steep", 1280, 960, .steep),
            ("XS front steep", 1920, 1440, .steep)
        ]
        for source in sources {
            let front = try self.cameraBuffer(width: source.width, height: source.height, pattern: source.pattern)
            let back = try self.cameraBuffer(width: source.height, height: source.width, pattern: .smooth)
            for orientation in Self.orientations {
                let frames: [DualCameraPosition: DualRoundVideoCameraFrame] = [
                    .front: self.frame(front, orientation: orientation),
                    .back: self.frame(back, orientation: orientation)
                ]
                for shape in [DualRoundVideoShape.circle, .heart] {
                    for (name, layout) in [("front", self.single(.front, shape: shape)), ("back", self.single(.back, shape: shape)), ("dual", self.dual(.front, shape: shape)), ("flip", self.flip(shape: shape))] {
                        let label = "\(source.name), orientation \(orientation.rawValue), \(shape), \(name)"
                        let (expected, drawn, isDrawn) = try self.drawBoth(frames: frames, layout: layout)
                        XCTAssertTrue(isDrawn, label)
                        let a = self.bytes(of: expected)
                        let b = self.bytes(of: drawn)
                        XCTAssertEqual(a.count, b.count, label)
                        let (largest, at) = self.largestDifference(a, b)
                        let pixel = at / 4
                        XCTAssertLessThanOrEqual(largest, 1, "\(label): \(largest) at (\(pixel % self.geometry.width), \(pixel / self.geometry.width)) channel \(at % 4)")
                    }
                }
            }
        }
    }

    /// The writer's encoder reads the buffer's attachments (its colour, among them): the frame leaves tagged as the
    /// compositor leaves it.
    func testTheFileFrameIsTaggedAsTheCompositorTagsIt() throws {
        let camera = try self.cameraBuffer(width: 128, height: 96, pattern: .smooth)
        let (expected, drawn, isDrawn) = try self.drawBoth(frames: [.front: self.frame(camera, orientation: .right)], layout: self.single(.front, shape: .circle))
        XCTAssertTrue(isDrawn)
        for mode in [CVAttachmentMode.shouldPropagate, .shouldNotPropagate] {
            let expectedAttachments = CVBufferCopyAttachments(expected, mode) as? [String: Any] ?? [:]
            let drawnAttachments = CVBufferCopyAttachments(drawn, mode) as? [String: Any] ?? [:]
            XCTAssertEqual(Set(drawnAttachments.keys), Set(expectedAttachments.keys), "\(mode)")
            for (key, value) in expectedAttachments {
                XCTAssertEqual(String(describing: drawnAttachments[key].map { $0 as AnyObject }), String(describing: value as AnyObject), key)
            }
        }
    }

    /// The sides it draws: each camera the layout draws there, from that camera's own picture as it came; anything
    /// else (a picture standing in for a camera, a masked or effect picture, a camera without its frame) is left to
    /// the compositor.
    func testASideWhosePictureIsNotItsCamerasOwnGoesToTheCompositor() throws {
        let front = self.frame(try self.cameraBuffer(width: 128, height: 96, pattern: .smooth), orientation: .right)
        let back = self.frame(try self.cameraBuffer(width: 96, height: 128, pattern: .smooth), orientation: .up)
        let frames: [DualCameraPosition: DualRoundVideoCameraFrame] = [.front: front, .back: back]
        let images = frames.mapValues { $0.image }

        let sides = DualRoundVideoDirectRenderer.sides(of: self.single(.front, shape: .circle), images: images, frames: frames)
        XCTAssertEqual(sides?.map { $0.camera }, [.front])
        XCTAssertEqual(sides?.map { $0.side }, [.main])
        let both = DualRoundVideoDirectRenderer.sides(of: self.dual(.back, shape: .circle), images: images, frames: frames)
        XCTAssertEqual(both?.map { $0.camera }, [.back, .front])
        XCTAssertEqual(both?.map { $0.side }, [.main, .secondary])
        // A flip draws its new face on the main side and the old one on the other.
        let flipped = DualRoundVideoDirectRenderer.sides(of: self.flip(shape: .circle), images: images, frames: frames)
        XCTAssertEqual(flipped?.map { $0.camera }, [.back, .front])

        // The other camera's picture standing in.
        XCTAssertNil(DualRoundVideoDirectRenderer.sides(of: self.single(.front, shape: .circle), images: [.back: back.image], frames: frames))
        // A mask's picture.
        var masked = images
        masked[.front] = front.image.applyingFilter("CIColorInvert")
        XCTAssertNil(DualRoundVideoDirectRenderer.sides(of: self.single(.front, shape: .circle), images: masked, frames: frames))
        // No frame kept for it.
        XCTAssertNil(DualRoundVideoDirectRenderer.sides(of: self.single(.front, shape: .circle), images: images, frames: [.back: back]))
        // The second side's camera, standing in, though the main side's is its own.
        XCTAssertNil(DualRoundVideoDirectRenderer.sides(of: self.dual(.front, shape: .circle), images: [.front: front.image, .back: front.image], frames: frames))
    }

    func testABufferItCannotReadIsLeftToTheCompositor() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let renderer = try XCTUnwrap(DualRoundVideoDirectRenderer(device: device))
        let camera = try self.cameraBuffer(width: 128, height: 96, pattern: .smooth, format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        let frame = self.frame(camera, orientation: .right)
        let target = try self.buffer(width: self.geometry.width, height: self.geometry.height)
        let before = self.bytes(of: target)
        XCTAssertFalse(renderer.renderSides(frames: [.front: frame], images: [.front: frame.image], layout: self.single(.front, shape: .circle), geometry: self.geometry, into: target, queue: queue))
        XCTAssertEqual(self.bytes(of: target), before)
    }
}
