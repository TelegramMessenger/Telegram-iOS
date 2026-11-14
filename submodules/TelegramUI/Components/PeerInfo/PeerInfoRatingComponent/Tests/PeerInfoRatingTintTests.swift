import XCTest
import UIKit
@testable import PeerInfoRatingComponent

/// The badge drawn as two tinted layers (`ratingTintableImages`): its shape, white, tinted with the background colour; the
/// number, white, tinted with the foreground colour above it. Under a clear number the shape is the cut one (the number cut
/// out); under a visible one the solid one, since a number laid over its own hole leaves a seam of the background at its
/// edges (up to a quarter of it). A colour change then animates as a layer property (the profile's look switch), and the
/// two layers must show exactly the badge `ratingBackgroundImage` draws in those colours.
final class PeerInfoRatingTintTests: XCTestCase {
    private let badgeSize = CGSize(width: 26.0, height: 26.0)
    private let scale: CGFloat = 3.0

    /// The test bundle, which carries the badges' SVGs (`profile_level*_inner.svg`).
    private var resources: Bundle {
        return Bundle(for: PeerInfoRatingTintTests.self)
    }

    /// Premultiplied RGBA bytes of `image` at its pixel size.
    private func pixels(_ image: UIImage) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let cgImage = image.cgImage else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (width, height, bytes) : nil
    }

    /// Premultiplied channels of `color` in 0...1 (device RGB).
    private func premultiplied(_ color: UIColor) -> [CGFloat] {
        var r: CGFloat = 0.0, g: CGFloat = 0.0, b: CGFloat = 0.0, a: CGFloat = 0.0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r * a, g * a, b * a, a]
    }

    func testTheShapeIsDrawnFromTheTestBundle() {
        guard let image = ratingBackgroundImage(level: 5, size: self.badgeSize, backgroundColor: .black, foregroundColor: .clear, scale: self.scale, bundle: self.resources), let drawn = self.pixels(image) else {
            XCTFail("no badge drawn")
            return
        }
        var opaque = 0
        for index in stride(from: 3, to: drawn.bytes.count, by: 4) where drawn.bytes[index] > 200 {
            opaque += 1
        }
        XCTAssertGreaterThan(opaque, 1000, "the level's SVG did not reach the test bundle")
    }

    func testTintedLayersComposeToTheDrawnBadge() {
        // The look switch's pairs (colored look: white shape, the gradient's colour in the number; plain look: the accent
        // with a white number) and the photo's (white with the number cut out).
        let pairs: [(background: UIColor, foreground: UIColor)] = [
            (.white, UIColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1.0)),
            (UIColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1.0), .white),
            (.white, .clear)
        ]
        for level in [1, 8, 25, 88, 100, 999] {
            guard let layers = ratingTintableImages(level: level, size: self.badgeSize, scale: self.scale, bundle: self.resources), let solidShape = self.pixels(layers.shape), let cutShape = self.pixels(layers.cutShape) else {
                XCTFail("no layers for level \(level)")
                continue
            }
            let number = layers.number.flatMap { self.pixels($0) }
            for pair in pairs {
                let shape = pair.foreground.cgColor.alpha < 1.0 ? cutShape : solidShape
                guard let reference = ratingBackgroundImage(level: level, size: self.badgeSize, backgroundColor: pair.background, foregroundColor: pair.foreground, scale: self.scale, bundle: self.resources).flatMap({ self.pixels($0) }) else {
                    XCTFail("no reference for level \(level)")
                    continue
                }
                XCTAssertEqual(reference.width, shape.width)
                XCTAssertEqual(reference.height, shape.height)
                let background = self.premultiplied(pair.background)
                let foreground = self.premultiplied(pair.foreground)
                var worst = 0
                for pixel in 0 ..< (shape.width * shape.height) {
                    // The layer's multiply colour on white premultiplied contents, then the number over the shape.
                    let numberAlpha = (number.map { CGFloat($0.bytes[pixel * 4 + 3]) / 255.0 } ?? 0.0) * foreground[3]
                    for channel in 0 ..< 4 {
                        let shapeValue = CGFloat(shape.bytes[pixel * 4 + channel]) / 255.0 * background[channel]
                        let numberValue = (number.map { CGFloat($0.bytes[pixel * 4 + channel]) / 255.0 } ?? 0.0) * foreground[channel]
                        let composite = numberValue + shapeValue * (1.0 - numberAlpha)
                        let difference = abs(Int((composite * 255.0).rounded()) - Int(reference.bytes[pixel * 4 + channel]))
                        worst = max(worst, difference)
                    }
                }
                XCTAssertLessThanOrEqual(worst, 3, "level \(level), \(pair): the layers differ from the drawn badge by \(worst)/255")
            }
        }
    }
}
