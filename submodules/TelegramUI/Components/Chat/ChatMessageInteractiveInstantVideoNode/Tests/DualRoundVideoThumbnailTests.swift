import XCTest
import UIKit
import Display
import TelegramCore
import DualRoundVideoModel
import DualRoundVideoMessageData

/// A dual message's thumbnail in the small round box of a reply header, the input's reply panel and a row of the voice
/// messages list: the message at its start, its outline as large as the box, where a plain round video has a circle.
final class DualRoundVideoThumbnailTests: XCTestCase {
    private static let scale: CGFloat = 3.0

    private func metadata(shape: DualRoundVideoShape?, isDualEnabled: Bool = true) -> DualRoundVideoMetadata {
        return DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: isDualEnabled), inputs: shape.flatMap { [DualRoundVideoTimedInput(time: 0.0, input: .setShape($0, animated: false))] } ?? [], reactions: [], flips: [])
    }

    private func picture(side: Int, _ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { draw($0.cgContext) }
    }

    /// The message drawn at its start over its canvas, flattened onto white, as the sender keeps it: red in its outline.
    private func drawnStart(_ layout: DualRoundVideoMessageLayout) -> UIImage {
        let side = 576
        return self.picture(side: side) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.setFillColor(UIColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0).cgColor)
            context.addPath(layout.startOutline(inCanvas: CGRect(x: 0, y: 0, width: side, height: side)))
            context.fillPath()
        }
    }

    /// As the reply header asks for it: a round box, the picture 2 pt larger.
    private func arguments(side: CGFloat) -> TransformImageArguments {
        return TransformImageArguments(corners: ImageCorners(radius: side / 2.0), imageSize: CGSize(width: side + 2.0, height: side + 2.0), boundingSize: CGSize(width: side, height: side), intrinsicInsets: UIEdgeInsets(), scale: Self.scale)
    }

    private struct Pixel {
        var r: Int
        var g: Int
        var b: Int
        var a: Int
    }

    /// `image`'s pixels, premultiplied, rows from the top.
    private func pixels(_ image: UIImage?) throws -> (side: Int, at: (Int, Int) -> Pixel) {
        let cgImage = try XCTUnwrap(image?.cgImage)
        let side = cgImage.width
        XCTAssertEqual(cgImage.height, side)
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let context = try XCTUnwrap(CGContext(data: &data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        let result = data
        return (side, { x, y in
            let offset = (y * side + x) * 4
            return Pixel(r: Int(result[offset]), g: Int(result[offset + 1]), b: Int(result[offset + 2]), a: Int(result[offset + 3]))
        })
    }

    private func bounds(side: Int, at: (Int, Int) -> Pixel) -> CGRect {
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0 ..< side {
            for x in 0 ..< side where at(x, y).a > 127 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// Whatever shape the message starts in, no white of the drawn start's background shows, at the edge either, and the
    /// shape is as large as the box.
    func testAThumbnailIsTheStartsShapeAsLargeAsTheBoxWithNoWhite() throws {
        for shape in [nil, DualRoundVideoShape.heart, .hexagon, .squircle] {
            for isDualEnabled in [true, false] {
                let name = "\(shape.map { "\($0)" } ?? "circle"), dual \(isDualEnabled)"
                let layout = DualRoundVideoMessageLayout.recorded(self.metadata(shape: shape, isDualEnabled: isDualEnabled))
                let context = try XCTUnwrap(dualRoundVideoThumbnailContext(image: self.drawnStart(layout), layout: layout, arguments: self.arguments(side: 34.0)))
                let (side, at) = try self.pixels(context.generateImage())
                XCTAssertEqual(side, 102)

                var whitest = 0
                for y in 0 ..< side {
                    for x in 0 ..< side {
                        whitest = max(whitest, at(x, y).g)
                    }
                }
                XCTAssertLessThan(whitest, 24, "\(name): white shows")

                let bounds = self.bounds(side: side, at: at)
                XCTAssertEqual(max(bounds.width, bounds.height), CGFloat(side), accuracy: 1.0, "\(name): \(bounds)")
                XCTAssertEqual(bounds.midX, CGFloat(side) / 2.0, accuracy: 1.0, "\(name): \(bounds)")
                XCTAssertEqual(bounds.midY, CGFloat(side) / 2.0, accuracy: 1.0, "\(name): \(bounds)")
                XCTAssertGreaterThan(at(side / 2, side / 2).r, 240, name)
                XCTAssertEqual(at(0, side - 1).a, 0, "\(name): the box's corner is clear")
            }
        }
    }

    /// The heart is upright: its cleft at the top, its point at the bottom.
    func testAHeartIsUpright() throws {
        let layout = DualRoundVideoMessageLayout.recorded(self.metadata(shape: .heart, isDualEnabled: false))
        let context = try XCTUnwrap(dualRoundVideoThumbnailContext(image: self.drawnStart(layout), layout: layout, arguments: self.arguments(side: 34.0)))
        let (side, at) = try self.pixels(context.generateImage())
        XCTAssertEqual(at(side / 2, 4).a, 0, "the cleft")
        XCTAssertGreaterThan(at(side / 2, side - 8).a, 200, "the point")
        XCTAssertEqual(at(4, side - 8).a, 0)
        XCTAssertEqual(at(side - 5, side - 8).a, 0)
    }

    /// The picture is upright too: a received copy's is a picture of the camera in the big circle with the canvas around
    /// it, its top half blue here.
    func testThePictureIsUpright() throws {
        let layout = DualRoundVideoMessageLayout.recorded(self.metadata(shape: nil, isDualEnabled: false))
        let image = self.picture(side: 100) { context in
            context.setFillColor(UIColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
            context.setFillColor(UIColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0).cgColor)
            context.fill(CGRect(x: 0, y: 50, width: 100, height: 50))
        }
        let context = try XCTUnwrap(dualRoundVideoThumbnailContext(image: image, layout: layout, arguments: self.arguments(side: 34.0)))
        let (side, at) = try self.pixels(context.generateImage())
        XCTAssertGreaterThan(at(side / 2, side / 4).b, 240)
        XCTAssertGreaterThan(at(side / 2, side * 3 / 4).r, 240)
    }

    /// A received copy has pictures of the file's whole frame only, both cameras side by side on white. Its thumbnail is
    /// what the sender's is: each camera in its own circle.
    func testAReceivedCopysSmallCircleShowsItsOwnCamera() throws {
        let frame = DualRoundVideoFrameGeometry.standard
        let whole = self.picture(side: frame.width) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
            context.setFillColor(UIColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0).cgColor)
            context.fill(frame.rect(of: .main))
            context.setFillColor(UIColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0).cgColor)
            context.fill(frame.rect(of: .secondary))
        }
        let wholeFrame = try XCTUnwrap(whole.cgImage)
        for (shape, isDualEnabled) in [(nil, true), (DualRoundVideoShape.heart, true), (nil, false)] {
            let layout = DualRoundVideoMessageLayout.recorded(self.metadata(shape: shape, isDualEnabled: isDualEnabled))
            let start = UIImage(cgImage: try XCTUnwrap(dualRoundVideoStartPicture(wholeFrame: wholeFrame, layout: layout)))
            let context = try XCTUnwrap(dualRoundVideoThumbnailContext(image: start, layout: layout, arguments: self.arguments(side: 34.0)))
            let (side, at) = try self.pixels(context.generateImage())
            let name = "\(shape.map { "\($0)" } ?? "circle"), dual \(isDualEnabled)"

            var blue = CGRect.null
            for y in 0 ..< side {
                for x in 0 ..< side {
                    let pixel = at(x, y)
                    XCTAssertLessThan(pixel.g, 24, "\(name): white shows at \(x), \(y)")
                    if pixel.b > 200 {
                        blue = blue.union(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
            }
            XCTAssertGreaterThan(at(side / 2, side / 2).r, 240, name)
            if isDualEnabled {
                // The small circle, at the top right, as wide as it is high.
                XCTAssertGreaterThan(blue.minX, CGFloat(side) * 0.5, "\(name): \(blue)")
                XCTAssertLessThan(blue.maxY, CGFloat(side) * 0.5, "\(name): \(blue)")
                XCTAssertEqual(blue.width, blue.height, accuracy: 2.0, "\(name): \(blue)")
                XCTAssertGreaterThan(blue.width, CGFloat(side) * 0.2, "\(name): \(blue)")
            } else {
                XCTAssertTrue(blue.isNull, "\(name): \(blue)")
            }
        }
    }

    /// The voice messages list darkens its rows' pictures under their play button: inside the shape only.
    func testAnOverlayDarkensTheShapeOnly() throws {
        let layout = DualRoundVideoMessageLayout.recorded(self.metadata(shape: .heart))
        let context = try XCTUnwrap(dualRoundVideoThumbnailContext(image: self.drawnStart(layout), layout: layout, arguments: self.arguments(side: 40.0), overlayColor: UIColor(white: 0.0, alpha: 0.3)))
        let (side, at) = try self.pixels(context.generateImage())
        XCTAssertEqual(Double(at(side / 2, side / 2).r), 255.0 * 0.7, accuracy: 3.0)
        XCTAssertEqual(at(side / 2, side / 2).a, 255)
        XCTAssertEqual(at(0, side - 1).a, 0)
    }

    /// Display metadata that fails its check plays one camera in a circle, and so is its thumbnail: `image` is that
    /// circle's square.
    func testAMessageThatPlaysPlainIsACircle() throws {
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: self.metadata(shape: .heart), sides: DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)]), timescale: 600))
        let layout = try XCTUnwrap(DualRoundVideoMessageLayout.failing(DualRoundVideoDisplayEvents(events: events + [DualRoundVideoDisplayEvent(pts: 1, isInstant: false, data: .pipMove(x: 20000, y: 0))], frameWidth: 848, frameHeight: 848, duration: 2.0)))
        let image = self.picture(side: 100) { context in
            context.setFillColor(UIColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        let context = try XCTUnwrap(dualRoundVideoThumbnailContext(image: image, layout: layout, arguments: self.arguments(side: 34.0)))
        let (side, at) = try self.pixels(context.generateImage())
        XCTAssertGreaterThan(at(side / 2, 1).a, 200)
        XCTAssertGreaterThan(at(1, side / 2).a, 200)
        XCTAssertEqual(at(6, 6).a, 0)
        XCTAssertEqual(at(side - 7, side - 7).a, 0)
    }

    /// No picture at hand draws nothing: the box may still show another message's.
    func testNoPictureIsAClearBox() throws {
        let layout = DualRoundVideoMessageLayout.recorded(self.metadata(shape: .heart))
        let context = try XCTUnwrap(dualRoundVideoThumbnailContext(image: nil, layout: layout, arguments: self.arguments(side: 34.0), overlayColor: UIColor(white: 0.0, alpha: 0.3)))
        let (side, at) = try self.pixels(context.generateImage())
        XCTAssertEqual(at(side / 2, side / 2).a, 0)
    }
}
