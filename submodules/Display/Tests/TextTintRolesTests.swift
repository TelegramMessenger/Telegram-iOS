import XCTest
import UIKit
@testable import Display

/// A text in several colours drawn as tinted layers (`TextTintRoles`): one layer per colour role, the role's runs in white
/// and the rest clear, coloured by the layer's multiply colour; the emoji in a layer of their own, untinted. A colour change
/// then animates as a layer property (Profile v2's look switch), and the layers must show exactly the text drawn in its
/// colours.
final class TextTintRolesTests: XCTestCase {
    private let font = UIFont.systemFont(ofSize: 17.0)
    private let body = UIColor(red: 0.10, green: 0.20, blue: 0.30, alpha: 1.0)
    private let link = UIColor(red: 0.00, green: 0.48, blue: 1.00, alpha: 1.0)

    /// "Hi " with no role (role 0), "@link" in role 1 underlined (with an explicit underline colour), " 😀 end" in role 0.
    private func text() -> NSAttributedString {
        let result = NSMutableAttributedString(string: "Hi ", attributes: [.font: self.font])
        result.append(NSAttributedString(string: "@link", attributes: [.font: self.font, TextTintRoles.roleKey: 1, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: UIColor.red]))
        result.append(NSAttributedString(string: " \u{1F600} end", attributes: [.font: self.font, TextTintRoles.roleKey: 0]))
        return result
    }

    private func color(_ text: NSAttributedString, at index: Int) -> UIColor? {
        return text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? UIColor
    }

    private func alpha(_ color: UIColor?) -> CGFloat {
        var white: CGFloat = 0.0
        var alpha: CGFloat = 0.0
        color?.getWhite(&white, alpha: &alpha)
        return alpha
    }

    func test_roleCountIsTheHighestRolePlusOne_aTextWithoutRolesHasOne() {
        XCTAssertEqual(TextTintRoles.roleCount(self.text()), 2)
        XCTAssertEqual(TextTintRoles.roleCount(NSAttributedString(string: "plain", attributes: [.font: self.font])), 1)
    }

    func test_aRolesTextIsWhiteInItsRunsAndClearElsewhere_runsWithoutARoleAreRoleZero() {
        let text = self.text()
        let bodyText = TextTintRoles.roleText(text, role: 0)
        XCTAssertEqual(bodyText.string, text.string)
        XCTAssertEqual(self.color(bodyText, at: 0), .white, "no role: role 0")
        XCTAssertEqual(self.alpha(self.color(bodyText, at: 3)), 0.0, "the link is clear in the body's layer")
        XCTAssertEqual(self.color(bodyText, at: 12), .white)
        let linkText = TextTintRoles.roleText(text, role: 1)
        XCTAssertEqual(self.alpha(self.color(linkText, at: 0)), 0.0)
        XCTAssertEqual(self.color(linkText, at: 3), .white)
        XCTAssertNotNil(linkText.attribute(.underlineStyle, at: 3, effectiveRange: nil), "the underline stays with its run")
        XCTAssertNil(linkText.attribute(.underlineColor, at: 3, effectiveRange: nil), "and takes the run's colour, so the role's tint")
    }

    func test_theEmojiTextIsWhiteWithoutDecorations() {
        let emojiText = TextTintRoles.emojiText(self.text())
        XCTAssertEqual(emojiText.string, self.text().string)
        var decorated = false
        emojiText.enumerateAttributes(in: NSRange(location: 0, length: emojiText.length), options: []) { attributes, _, _ in
            if attributes[.underlineStyle] != nil || attributes[.strikethroughStyle] != nil || attributes[NSAttributedString.Key("TelegramBackground")] != nil {
                decorated = true
            }
            XCTAssertEqual(attributes[.foregroundColor] as? UIColor, .white)
        }
        XCTAssertFalse(decorated, "the role layers draw the underlines, in their tints")
    }

    /// `text` laid out and drawn by a text view drawing `types`, as premultiplied RGBA bytes at scale 1.
    private func draw(_ text: NSAttributedString, types: TextNode.RenderContentTypes, size: CGSize) -> [UInt8] {
        let view = ImmediateTextView()
        view.renderContentTypes = types
        view.attributedText = text
        let _ = view.updateLayout(CGSize(width: 400.0, height: 100.0))
        view.frame = CGRect(origin: CGPoint(), size: size)
        let width = Int(size.width)
        let height = Int(size.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: 0.0, y: CGFloat(height))
            context.scaleBy(x: 1.0, y: -1.0)
            UIGraphicsPushContext(context)
            view.draw(view.bounds)
            UIGraphicsPopContext()
        }
        return bytes
    }

    func test_theTintedLayersComposeToTheTextInItsColours() {
        let text = self.text()
        // The reference: role 0 in the body's colour, role 1 in the link's, the underline in its run's colour.
        let reference = NSMutableAttributedString(attributedString: text)
        reference.removeAttribute(.underlineColor, range: NSRange(location: 0, length: reference.length))
        reference.addAttribute(.foregroundColor, value: self.body, range: NSRange(location: 0, length: reference.length))
        reference.addAttribute(.foregroundColor, value: self.link, range: NSRange(location: 3, length: 5))

        let measure = ImmediateTextView()
        measure.attributedText = reference
        let measured = measure.updateLayout(CGSize(width: 400.0, height: 100.0))
        let size = CGSize(width: ceil(measured.width), height: ceil(measured.height))

        let expected = self.draw(reference, types: .all, size: size)
        let tints: [[CGFloat]] = [self.body, self.link].map { color in
            var r: CGFloat = 0.0, g: CGFloat = 0.0, b: CGFloat = 0.0, a: CGFloat = 0.0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a]
        }
        var layers: [(bytes: [UInt8], tint: [CGFloat])] = []
        for role in 0 ..< TextTintRoles.roleCount(text) {
            layers.append((self.draw(TextTintRoles.roleText(text, role: role), types: TextNode.RenderContentTypes.all.subtracting(.emoji), size: size), tints[role]))
        }
        layers.append((self.draw(TextTintRoles.emojiText(text), types: .emoji, size: size), [1.0, 1.0, 1.0, 1.0]))

        var worst = 0
        var drawn = 0
        for pixel in 0 ..< Int(size.width * size.height) {
            var composite: [CGFloat] = [0.0, 0.0, 0.0, 0.0]
            for layer in layers {
                // The layer's multiply colour, then the layer over what is below.
                let source = (0 ..< 4).map { CGFloat(layer.bytes[pixel * 4 + $0]) / 255.0 * layer.tint[$0] }
                composite = (0 ..< 4).map { source[$0] + composite[$0] * (1.0 - source[3]) }
            }
            if expected[pixel * 4 + 3] > 0 {
                drawn += 1
            }
            for channel in 0 ..< 4 {
                worst = max(worst, abs(Int((composite[channel] * 255.0).rounded()) - Int(expected[pixel * 4 + channel])))
            }
        }
        XCTAssertGreaterThan(drawn, 100, "the reference draws the text")
        XCTAssertLessThanOrEqual(worst, 3, "the layers differ from the text drawn in its colours by \(worst)/255")
    }
}
