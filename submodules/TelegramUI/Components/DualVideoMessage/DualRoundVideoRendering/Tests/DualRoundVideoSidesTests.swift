import XCTest
import CoreGraphics
import CoreImage
import CoreVideo
import DualRoundVideoModel
import DualRoundVideoRendering

/// The side-by-side file's frame: each side holds its camera's picture so that the message drawn from the sides is the
/// frame the compositor draws from the cameras.
final class DualRoundVideoSidesTests: XCTestCase {
    private let geometry = DualRoundVideoFrameGeometry.standard
    private let outputSide = 576
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// A 4:3 camera picture with a smooth pattern, steep enough that a picture placed a few pixels off shows.
    private func cameraImage(_ value: (Double, Double) -> (Double, Double, Double)) -> CIImage {
        let width = 640
        let height = 480
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let (r, g, b) = value(Double(x), Double(y))
                let i = (y * width + x) * 4
                pixels[i] = UInt8(max(0.0, min(255.0, (r * 255.0).rounded())))
                pixels[i + 1] = UInt8(max(0.0, min(255.0, (g * 255.0).rounded())))
                pixels[i + 2] = UInt8(max(0.0, min(255.0, (b * 255.0).rounded())))
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: self.sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return CIImage(cgImage: image)
    }

    private func cameras() -> [DualCameraPosition: CIImage] {
        return [
            .front: self.cameraImage { x, y in (0.5 + 0.45 * sin(x / 20.0), 0.5 + 0.45 * sin(y / 17.0), 0.3) },
            .back: self.cameraImage { x, y in (0.3, 0.5 + 0.45 * sin((x + y) / 23.0), 0.5 + 0.45 * cos(x / 19.0)) }
        ]
    }

    private func layouts() -> [(String, DualRoundVideoLayout)] {
        var result: [(String, DualRoundVideoLayout)] = []
        let rest = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        result.append(("rest", rest))
        let dual = DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .back, isDualEnabled: true))
        result.append(("dual rest", dual))
        var swap = dual
        swap.front.scale = 0.46
        swap.back.scale = 0.46
        result.append(("mid-swap", swap))
        var heart = rest
        heart.shape = DualRoundVideoShape.heart.profile
        result.append(("heart main", heart))
        var jelly = dual
        jelly.front.stretch = 0.2
        result.append(("PiP jelly", jelly))
        var flip = rest
        flip.stickerFlip = DualRoundVideoStickerFlip(oldFace: .front, newFace: .back, progress: 0.3, direction: DualRoundVideoStickerFlip.defaultDirection)
        result.append(("flip", flip))
        return result
    }

    private func makePixelBuffer() -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        CVPixelBufferCreate(kCFAllocatorDefault, self.geometry.width, self.geometry.height, kCVPixelFormatType_32BGRA, attributes, &buffer)
        return buffer!
    }

    /// The buffer's bytes, BGRA, rows from the top.
    private func bytes(of buffer: CVPixelBuffer) -> (pixels: [UInt8], rowBytes: Int) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        return (Array(UnsafeBufferPointer(start: base, count: rowBytes * CVPixelBufferGetHeight(buffer))), rowBytes)
    }

    /// A side of the file's frame as a picture at the origin (Core Image, y up).
    private func cut(_ side: DualRoundVideoFrameSide, from buffer: CVPixelBuffer) -> CIImage {
        let rect = self.geometry.rect(of: side)
        let height = CGFloat(self.geometry.height)
        let upRect = CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: self.sRGB])
            .cropped(to: upRect)
            .transformed(by: CGAffineTransform(translationX: -upRect.minX, y: -upRect.minY))
    }

    /// RGBA, premultiplied, rows from the top.
    private func pixels(of image: CIImage, context: CIContext) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: self.outputSide * self.outputSide * 4)
        context.render(image, toBitmap: &pixels, rowBytes: self.outputSide * 4, bounds: CGRect(x: 0, y: 0, width: self.outputSide, height: self.outputSide), format: .RGBA8, colorSpace: self.sRGB)
        return pixels
    }

    func testSidesReproduceComposite() {
        let compositor = DualRoundVideoCompositor(outputSide: self.outputSide)
        let cameras = self.cameras()
        for (name, layout) in self.layouts() {
            let buffer = self.makePixelBuffer()
            compositor.renderSides(images: cameras, layout: layout, geometry: self.geometry, into: buffer)
            let left = layout.leftCamera
            let sides: [DualCameraPosition: CIImage] = [
                left: self.cut(.main, from: buffer),
                left.other: self.cut(.secondary, from: buffer)
            ]
            let fromSides = self.pixels(of: DualRoundVideoCompositor.compose(sides: sides, layout: layout, side: CGFloat(self.outputSide)), context: compositor.context)
            let fromCameras = self.pixels(of: DualRoundVideoCompositor.compose(images: cameras, layout: layout, side: CGFloat(self.outputSide)), context: compositor.context)
            var counted = 0
            var matching = 0
            var worst = 0
            for i in stride(from: 0, to: fromCameras.count, by: 4) where fromSides[i + 3] >= 250 || fromCameras[i + 3] >= 250 {
                counted += 1
                var delta = 0
                for channel in 0 ..< 4 {
                    delta = max(delta, abs(Int(fromSides[i + channel]) - Int(fromCameras[i + channel])))
                }
                worst = max(worst, delta)
                if delta <= 3 {
                    matching += 1
                }
            }
            XCTAssertGreaterThan(counted, 10_000, "\(name): nothing drawn")
            let share = counted > 0 ? Double(matching) / Double(counted) : 0.0
            XCTAssertGreaterThanOrEqual(share, 0.99, "\(name): \(matching) of \(counted) opaque pixels within 3/255 (worst \(worst))")
        }
    }

    /// A camera the layout does not draw is not recorded: its side is white, on a phone that runs both cameras (whose
    /// picture of it the compositor is given all the same) and for the server's thumbnails and the clients that show
    /// the file's whole frame.
    func testACameraOffScreenIsNotRecorded() {
        let compositor = DualRoundVideoCompositor(outputSide: self.outputSide)
        let cameras = self.cameras()
        for (name, layout) in self.layouts() {
            let buffer = self.makePixelBuffer()
            compositor.renderSides(images: cameras, layout: layout, geometry: self.geometry, into: buffer)
            let (pixels, rowBytes) = self.bytes(of: buffer)
            let rect = self.geometry.rect(of: .secondary)
            var notWhite = 0
            for y in Int(rect.minY) ..< Int(rect.maxY) {
                for x in Int(rect.minX) ..< Int(rect.maxX) {
                    let i = y * rowBytes + x * 4
                    if pixels[i] != 255 || pixels[i + 1] != 255 || pixels[i + 2] != 255 {
                        notWhite += 1
                    }
                }
            }
            if layout.drawsPicture(of: layout.leftCamera.other) {
                XCTAssertGreaterThan(notWhite, Int(rect.width * rect.height) / 2, "\(name): the second camera on screen is recorded")
            } else {
                XCTAssertEqual(notWhite, 0, "\(name): the camera off screen is recorded")
            }
        }
        // Both kinds are checked.
        XCTAssertTrue(self.layouts().contains { !$0.1.drawsPicture(of: $0.1.leftCamera.other) })
        XCTAssertTrue(self.layouts().contains { $0.1.drawsPicture(of: $0.1.leftCamera.other) })
    }

    func testUnusedAreaIsWhite() {
        let compositor = DualRoundVideoCompositor(outputSide: self.outputSide)
        let cameras = self.cameras()
        for (name, layout) in self.layouts() {
            let buffer = self.makePixelBuffer()
            compositor.renderSides(images: cameras, layout: layout, geometry: self.geometry, into: buffer)
            let (pixels, rowBytes) = self.bytes(of: buffer)
            var notWhite = 0
            for y in 0 ..< self.geometry.height {
                for x in 0 ..< self.geometry.width {
                    let unused = (x >= 576 && y >= 272 && y < 576) || y >= 576
                    guard unused else {
                        continue
                    }
                    let i = y * rowBytes + x * 4
                    if pixels[i] != 255 || pixels[i + 1] != 255 || pixels[i + 2] != 255 || pixels[i + 3] != 255 {
                        notWhite += 1
                    }
                }
            }
            XCTAssertEqual(notWhite, 0, "\(name): pixels outside the sides that are not white")
        }
    }
}
