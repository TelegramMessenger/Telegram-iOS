import XCTest
import CoreGraphics
import CoreImage
import Metal
import DualRoundVideoModel
@testable import DualRoundVideoRendering

/// The glass disc leaves out its rim's work for pixels the rim does not reach (deep inside the outline, or clear outside
/// it): those come out exactly as the whole computation would draw them.
final class GlassDiscPlainPixelsTests: XCTestCase {
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func context() throws -> CIContext {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        return CIContext(mtlDevice: device, options: [.cacheIntermediates: false, .workingColorSpace: self.sRGB])
    }

    /// A picture with a pattern steep enough that a pixel sampled a little off shows, filling `rect` and clamped past it.
    private func picture(filling rect: CGRect) -> CIImage {
        let side = Int(rect.width.rounded(.up))
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let i = (y * side + x) * 4
                pixels[i] = UInt8((127.5 + 127.0 * sin(Double(x) / 7.0)).rounded())
                pixels[i + 1] = UInt8((127.5 + 127.0 * sin(Double(y) / 5.0)).rounded())
                pixels[i + 2] = UInt8((127.5 + 127.0 * cos(Double(x + y) / 11.0)).rounded())
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: self.sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return CIImage(cgImage: image)
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            .clampedToExtent()
    }

    /// RGBA, premultiplied, rows from the top, of `bounds`.
    private func pixels(of image: CIImage, bounds: CGRect, context: CIContext) -> [UInt8] {
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &pixels, rowBytes: width * 4, bounds: bounds, format: .RGBA8, colorSpace: self.sRGB)
        return pixels
    }

    func testLeftOutPixelsComeOutAsTheWholeComputationDrawsThem() throws {
        let context = try self.context()
        for shape in DualRoundVideoShape.allCases {
            for radius in [24.0, 150.0, 510.0] as [CGFloat] {
                for alpha in [1.0, 0.55] as [CGFloat] {
                    // Off the pixel grid, as a dragged circle is.
                    let rect = CGRect(x: 40.3, y: 60.7, width: radius * 2.0, height: radius * 2.0)
                    let picture = self.picture(filling: rect)
                    let skipping = try XCTUnwrap(GlassDisc.apply(image: picture, rect: rect, alpha: alpha, shape: shape.profile, skipsPlainPixels: true))
                    let whole = try XCTUnwrap(GlassDisc.apply(image: picture, rect: rect, alpha: alpha, shape: shape.profile, skipsPlainPixels: false))
                    let bounds = whole.extent.integral
                    XCTAssertEqual(skipping.extent.integral, bounds)
                    let a = self.pixels(of: skipping, bounds: bounds, context: context)
                    let b = self.pixels(of: whole, bounds: bounds, context: context)
                    let differing = zip(a, b).filter { $0 != $1 }.count
                    XCTAssertEqual(differing, 0, "\(shape), radius \(radius), alpha \(alpha): \(differing) bytes differ")
                }
            }
        }
    }

    /// The rim's work is left out for all but a thin ring: what the saving is for (and what makes the test above more
    /// than a comparison of the same computation with itself).
    func testACircleOnlyWorksOnItsRim() {
        let plain = GlassDisc.plainRegion(radius: 510.0, shape: .circle)
        XCTAssertGreaterThanOrEqual(plain.inside, 490.0)
        XCTAssertLessThanOrEqual(plain.outside, 513.0)
    }

    func testEveryShapeLeavesOutMostOfItsInside() {
        for shape in DualRoundVideoShape.allCases {
            let profile = shape.profile
            let plain = GlassDisc.plainRegion(radius: 510.0, shape: profile)
            let smallest = CGFloat(profile.radii.min() ?? 1.0) * 510.0
            XCTAssertGreaterThan(plain.inside, smallest * 0.5, "\(shape)")
            XCTAssertLessThan(plain.outside, profile.maxRadius * 510.0 + 20.0, "\(shape)")
        }
    }
}
