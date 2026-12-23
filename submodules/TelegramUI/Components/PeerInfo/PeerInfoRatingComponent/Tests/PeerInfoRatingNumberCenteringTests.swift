import XCTest
import UIKit
@testable import PeerInfoRatingComponent

final class PeerInfoRatingNumberCenteringTests: XCTestCase {
    private let badgeSize = CGSize(width: 26.0, height: 26.0)

    /// The horizontal extent of the image's visible pixels, in points.
    private func inkBounds(_ image: UIImage) -> (minX: CGFloat, maxX: CGFloat)? {
        guard let cgImage = image.cgImage else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let bounds: (Int, Int)? = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
                return nil
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            var minX = width
            var maxX = -1
            for y in 0 ..< height {
                for x in 0 ..< width where buffer[(y * width + x) * 4 + 3] > 0 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
            return maxX >= minX ? (minX, maxX) : nil
        }
        guard let (minX, maxX) = bounds else {
            return nil
        }
        return (CGFloat(minX) / image.scale, CGFloat(maxX + 1) / image.scale)
    }

    // #189: the number sits in the middle of the badge by what is drawn, not by its advance box: digits have side
    // bearings, and the system font's digits are proportional.
    func testNumberIsHorizontallyCenteredByItsGlyphs() {
        for level in [1, 7, 8, 11, 88, 100, 999] {
            guard let image = ratingBackgroundImage(level: level, size: self.badgeSize, backgroundColor: .clear, foregroundColor: .black, scale: 3.0), let ink = self.inkBounds(image) else {
                XCTFail("no number drawn for level \(level)")
                continue
            }
            let leftMargin = ink.minX
            let rightMargin = self.badgeSize.width - ink.maxX
            XCTAssertLessThanOrEqual(abs(leftMargin - rightMargin), 1.0 / image.scale + 0.01, "level \(level): left margin \(leftMargin), right margin \(rightMargin)")
        }
    }
}
