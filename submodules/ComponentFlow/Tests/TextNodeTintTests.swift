import XCTest
import UIKit
import Display
@testable import ComponentFlow

/// `TextNodeTint`: a list row's text in the tint mode (Profile v2's look switch). The text is drawn white with its colour
/// as the layer's multiply colour; its emoji go in an untinted twin, which exists only while there are any; off, the node
/// is left as it always drew.
final class TextNodeTintTests: XCTestCase {
    private let font = UIFont.systemFont(ofSize: 15.0)
    private let animated = ComponentTransition(animation: .curve(duration: 0.3, curve: .easeInOut))

    private func text(_ string: String, color: UIColor? = .red) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: self.font]
        if let color {
            attributes[.foregroundColor] = color
        }
        return NSAttributedString(string: string, attributes: attributes)
    }

    /// Why a tint's "first time" is kept as state: a layer that was never tinted reports opaque white, not nil.
    func testAFreshLayersMultiplyColourIsOpaqueWhite() {
        let layer = CALayer()
        XCTAssertNotNil(layer.layerTintColor)
        XCTAssertEqual(layer.layerTintColor?.components, [1.0, 1.0, 1.0, 1.0])
    }

    func testWhiteTextKeepsTheColourAsTheTint() {
        let (white, tint) = TextNodeTint.white(self.text("Peter"), enabled: true)
        XCTAssertEqual(tint, .red)
        XCTAssertEqual(white?.string, "Peter")
        XCTAssertEqual(white?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .white)
    }

    func testWhiteTextLeavesATextWithoutAColour() {
        let source = self.text("Peter", color: nil)
        let (white, tint) = TextNodeTint.white(source, enabled: true)
        XCTAssertNil(tint)
        XCTAssertTrue(white === source)
    }

    /// One tint per text: a text in several colours (a search highlight, a link) keeps them, untinted.
    func testWhiteTextLeavesATextInSeveralColours() {
        let source = NSMutableAttributedString(attributedString: self.text("Peter Isaac"))
        source.addAttribute(.foregroundColor, value: UIColor.blue, range: NSRange(location: 6, length: 5))
        let (white, tint) = TextNodeTint.white(source, enabled: true)
        XCTAssertNil(tint)
        XCTAssertTrue(white === source)
    }

    /// A custom emoji keeps its colour as the embedded item's (a template emoji is a sublayer the multiply colour does not
    /// reach), while its range stays white (a strikethrough through it is drawn in the range's colour, then tinted).
    func testWhiteTextKeepsACustomEmojisColour() {
        let source = NSMutableAttributedString(attributedString: self.text("Peter X"))
        source.addAttribute(NSAttributedString.Key(rawValue: "Attribute__CustomEmoji"), value: "emoji", range: NSRange(location: 6, length: 1))
        let (white, tint) = TextNodeTint.white(source, enabled: true)
        XCTAssertEqual(tint, .red)
        XCTAssertEqual(white?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .white)
        XCTAssertEqual(white?.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? UIColor, .white)
        XCTAssertEqual(white?.attribute(TextNode.embeddedItemColorKey, at: 6, effectiveRange: nil) as? UIColor, .red)
    }

    /// The twin lays out without underlines and strikethroughs (`TextNode` draws them whatever its content types, so a
    /// twin would paint them white over the tinted ones); they do not change the layout.
    func testTheTwinsArgumentsHaveNoDecorations() {
        let source = NSMutableAttributedString(attributedString: self.text("Peter Isaac"))
        source.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: 5))
        source.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 6, length: 5))
        let arguments = TextNodeLayoutArguments(attributedString: source, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 200.0, height: 100.0))
        let twin = TextNodeTint.twinArguments(arguments)
        XCTAssertNil(twin.attributedString?.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
        XCTAssertNil(twin.attributedString?.attribute(.underlineStyle, at: 6, effectiveRange: nil))
        XCTAssertEqual(twin.attributedString?.string, "Peter Isaac")
        XCTAssertEqual(twin.constrainedSize, arguments.constrainedSize)
        let plain = TextNodeLayoutArguments(attributedString: self.text("Peter"), maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 200.0, height: 100.0))
        XCTAssertTrue(TextNodeTint.twinArguments(plain) === plain)
    }

    func testWhiteTextOffLeavesTheText() {
        let source = self.text("Peter")
        let (white, tint) = TextNodeTint.white(source, enabled: false)
        XCTAssertNil(tint)
        XCTAssertTrue(white === source)
    }

    func testEnabledDrawsTheTextWithoutEmojiTintedAndTheTwinAbove() {
        let node = TextNode()
        let twin = TextNode()
        let tint = TextNodeTint()
        tint.apply(node: node, twin: twin, twinTextNode: twin, enabled: true, tint: .red, size: CGSize(width: 50.0, height: 20.0), transition: .immediate)
        XCTAssertEqual(node.renderContentTypes, TextNode.RenderContentTypes.all.subtracting(.emoji))
        XCTAssertTrue(twin.supernode === node)
        XCTAssertEqual(twin.renderContentTypes, .emoji)
        XCTAssertEqual(twin.frame, CGRect(x: 0.0, y: 0.0, width: 50.0, height: 20.0))
        XCTAssertFalse(twin.isUserInteractionEnabled)
        XCTAssertEqual(node.layer.layerTintColor, UIColor.red.cgColor)
        XCTAssertTrue(tint.twin === twin)
    }

    func testATwinNoLongerNeededLeaves() {
        let node = TextNode()
        let twin = TextNode()
        let tint = TextNodeTint()
        tint.apply(node: node, twin: twin, twinTextNode: twin, enabled: true, tint: .red, size: CGSize(width: 50.0, height: 20.0), transition: .immediate)
        tint.apply(node: node, twin: nil, twinTextNode: nil, enabled: true, tint: .red, size: CGSize(width: 50.0, height: 20.0), transition: .immediate)
        XCTAssertNil(twin.supernode)
        XCTAssertNil(tint.twin)
    }

    func testTheFirstTintIsImmediateAndALaterOneAnimates() {
        let node = TextNode()
        let tint = TextNodeTint()
        // A fresh layer's multiply colour is opaque white, not nil, so "first" cannot be read from the layer (this test
        // failed on that). No implicit actions, as for the app's view-backed text nodes outside an animation block
        // (measured in the app: setting a TextNode's multiply colour adds no animation); in the test process the
        // property's implicit action would add one. An explicit animation (the transition's) is added either way.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.apply(node: node, twin: nil, twinTextNode: nil, enabled: true, tint: .red, size: .zero, transition: self.animated)
        CATransaction.commit()
        XCTAssertNil(node.layer.animation(forKey: "contentsMultiplyColor"))
        tint.apply(node: node, twin: nil, twinTextNode: nil, enabled: true, tint: .blue, size: .zero, transition: self.animated)
        XCTAssertNotNil(node.layer.animation(forKey: "contentsMultiplyColor"))
        XCTAssertEqual(node.layer.layerTintColor, UIColor.blue.cgColor)
    }

    /// A text that comes back takes its tint at once rather than animating from a stale one.
    func testNoTintClearsTheTint() {
        let node = TextNode()
        let tint = TextNodeTint()
        tint.apply(node: node, twin: nil, twinTextNode: nil, enabled: true, tint: .red, size: .zero, transition: .immediate)
        tint.apply(node: node, twin: nil, twinTextNode: nil, enabled: true, tint: nil, size: .zero, transition: self.animated)
        XCTAssertNil(node.layer.layerTintColor)
        XCTAssertNil(node.layer.animation(forKey: "contentsMultiplyColor"))
    }

    func testOffAfterOnPutsTheNodeBack() {
        let node = TextNode()
        let twin = TextNode()
        let tint = TextNodeTint()
        tint.apply(node: node, twin: twin, twinTextNode: twin, enabled: true, tint: .red, size: CGSize(width: 50.0, height: 20.0), transition: .immediate)
        tint.apply(node: node, twin: nil, twinTextNode: nil, enabled: false, tint: nil, size: CGSize(width: 50.0, height: 20.0), transition: .immediate)
        XCTAssertEqual(node.renderContentTypes, .all)
        XCTAssertNil(node.layer.layerTintColor)
        XCTAssertNil(twin.supernode)
    }

    func testOffLeavesANodeItNeverTinted() {
        let node = TextNode()
        node.renderContentTypes = .text
        let tint = TextNodeTint()
        tint.apply(node: node, twin: nil, twinTextNode: nil, enabled: false, tint: nil, size: .zero, transition: .immediate)
        XCTAssertEqual(node.renderContentTypes, .text)
    }
}
