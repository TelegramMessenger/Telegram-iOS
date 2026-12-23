import XCTest
import UIKit
@testable import ChatListUI

/// `tintsText`: a message-type icon drawn in one translucent colour, whitened for a layer tint that carries that colour's
/// alpha itself: the white must be at full alpha, or the colour's alpha applies twice (wave 3's review I1).
final class ChatListTintIconTests: XCTestCase {
    private func filled(_ color: UIColor, size: CGSize = CGSize(width: 4.0, height: 4.0)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func pixel(_ image: UIImage) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let cgImage = image.cgImage!
        var data = [UInt8](repeating: 0, count: 4)
        data.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (data[0], data[1], data[2], data[3])
    }

    func test_translucentIcon_becomesOpaqueWhite() {
        let source = self.filled(UIColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 0.4))
        let white = chatListOpaqueWhiteIcon(source, sourceAlpha: 0.4)!
        let p = self.pixel(white)
        XCTAssertEqual(Int(p.a), 255, accuracy: 2)
        XCTAssertEqual(Int(p.r), 255, accuracy: 2)
        XCTAssertEqual(Int(p.g), 255, accuracy: 2)
        XCTAssertEqual(Int(p.b), 255, accuracy: 2)
    }

    func test_opaqueIcon_staysOpaqueWhite() {
        let source = self.filled(UIColor(red: 0.6, green: 0.6, blue: 0.65, alpha: 1.0))
        let p = self.pixel(chatListOpaqueWhiteIcon(source, sourceAlpha: 1.0)!)
        XCTAssertEqual(Int(p.a), 255, accuracy: 2)
        XCTAssertEqual(Int(p.r), 255, accuracy: 2)
    }

    /// An edge pixel half covered keeps its coverage: only the colour's alpha is divided out.
    func test_coverageKept() {
        let source = self.filled(UIColor(white: 0.5, alpha: 0.2))
        let p = self.pixel(chatListOpaqueWhiteIcon(source, sourceAlpha: 0.4)!)
        XCTAssertEqual(Int(p.a), 128, accuracy: 3)
    }

    func test_scaleKept() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3.0
        let source = UIGraphicsImageRenderer(size: CGSize(width: 2.0, height: 2.0), format: format).image { context in
            UIColor(white: 0.5, alpha: 0.4).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let white = chatListOpaqueWhiteIcon(source, sourceAlpha: 0.4)!
        XCTAssertEqual(white.scale, 3.0)
        XCTAssertEqual(white.size, CGSize(width: 2.0, height: 2.0))
    }
}
