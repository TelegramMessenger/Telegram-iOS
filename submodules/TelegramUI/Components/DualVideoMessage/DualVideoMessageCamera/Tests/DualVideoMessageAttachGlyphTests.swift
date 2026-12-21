import XCTest
import UIKit
@testable import DualVideoMessageCamera

/// After a delete the trash turns into the chat's attach glyph. The chat's glyph is a white template image its own view
/// tints; drawn as it is, the screen's copy took the inherited tint, the system blue, until the chat's own button took
/// over. The host hands it over in the chat's colour.
final class DualVideoMessageAttachGlyphTests: XCTestCase {
    private static func templateSquare() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: CGSize(width: 4.0, height: 4.0), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 4.0, height: 4.0))
        }.withRenderingMode(.alwaysTemplate)
    }

    /// The middle pixel (RGBA, 0...255) of the image drawn the way an image view without a tint of its own would: in a
    /// blue-tinted context, template images in the tint.
    private static func drawnColor(_ image: UIImage) -> [UInt8] {
        let imageView = UIImageView(image: image)
        imageView.tintColor = .systemBlue
        imageView.frame = CGRect(x: 0.0, y: 0.0, width: 4.0, height: 4.0)
        var pixels = [UInt8](repeating: 0, count: 4 * 4 * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return
            }
            imageView.layer.render(in: context)
        }
        let index = (2 * 4 + 2) * 4
        return Array(pixels[index ..< index + 4])
    }

    func testATemplateGlyphComesInTheChatsColour() {
        let glyph = DualVideoMessageCameraScreen.Host.attachGlyph(Self.templateSquare(), tintColor: UIColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0))
        XCTAssertEqual(glyph.renderingMode, .alwaysOriginal)
        let color = Self.drawnColor(glyph)
        XCTAssertGreaterThan(color[0], 240, "\(color)")
        XCTAssertLessThan(color[1], 15, "\(color)")
        XCTAssertLessThan(color[2], 15, "\(color)")
    }

    func testTheTemplateGlyphAsItIsWouldBeBlue() {
        // (What the screen drew before: the inherited tint.)
        let color = Self.drawnColor(Self.templateSquare())
        XCTAssertGreaterThan(color[2], 200, "\(color)")
        XCTAssertLessThan(color[0], 100, "\(color)")
    }

    func testAnImageInItsOwnColoursIsKept() {
        let image = Self.templateSquare().withRenderingMode(.alwaysOriginal)
        XCTAssertTrue(DualVideoMessageCameraScreen.Host.attachGlyph(image, tintColor: .red) === image)
    }
}
