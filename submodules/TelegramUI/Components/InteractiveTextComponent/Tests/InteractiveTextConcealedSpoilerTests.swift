import XCTest
import UIKit
import Display
import InteractiveTextComponent

/// A spoiler the text still conceals takes its own tap (the text node's recognizer reveals it). The News feed's row
/// asks the bubble's text whether a tap is on one (`concealedSpoilerContains`), so the row neither opens the post nor
/// highlights for it.
final class InteractiveTextConcealedSpoilerTests: XCTestCase {
    private let spoilerKey = NSAttributedString.Key(rawValue: "Attribute__Spoiler")

    private func makeNode(displayContentsUnderSpoilers: Bool) -> (InteractiveTextNode, CGSize) {
        let font = UIFont.systemFont(ofSize: 17.0)
        let string = NSMutableAttributedString(string: "Plain words SECRET plain again", attributes: [.font: font, .foregroundColor: UIColor.black])
        string.addAttribute(self.spoilerKey, value: true, range: NSRange(location: 12, length: 6))
        let node = InteractiveTextNode()
        let (layout, apply) = InteractiveTextNode.asyncLayout(node)(InteractiveTextNodeLayoutArguments(
            attributedString: string,
            maximumNumberOfLines: 0,
            truncationType: .end,
            constrainedSize: CGSize(width: 1000.0, height: 1000.0),
            displayContentsUnderSpoilers: displayContentsUnderSpoilers
        ))
        let _ = apply(InteractiveTextNode.ApplyArguments(
            animation: .None,
            spoilerTextColor: .black,
            spoilerEffectColor: .black,
            areContentAnimationsEnabled: false,
            spoilerExpandRect: nil
        ))
        node.frame = CGRect(origin: CGPoint(), size: layout.size)
        return (node, layout.size)
    }

    /// Points along the line's middle, split by whether the text has the spoiler there.
    private func probe(_ node: InteractiveTextNode, size: CGSize) -> (spoiler: [CGPoint], plain: [CGPoint]) {
        var spoiler: [CGPoint] = []
        var plain: [CGPoint] = []
        var x: CGFloat = 1.0
        while x < size.width - 1.0 {
            let point = CGPoint(x: x, y: size.height / 2.0)
            if let (_, attributes) = node.attributesAtPoint(point) {
                if attributes[self.spoilerKey] != nil {
                    spoiler.append(point)
                } else {
                    plain.append(point)
                }
            }
            x += 2.0
        }
        return (spoiler, plain)
    }

    func testAConcealedSpoilerTakesItsTap() {
        let (node, size) = self.makeNode(displayContentsUnderSpoilers: false)
        let points = self.probe(node, size: size)
        XCTAssertFalse(points.spoiler.isEmpty, "the probe finds the spoiler")
        XCTAssertFalse(points.plain.isEmpty, "the probe finds plain text")
        XCTAssertTrue(points.spoiler.allSatisfy { node.concealedSpoilerContains($0) })
        XCTAssertFalse(points.plain.contains { node.concealedSpoilerContains($0) })
    }

    func testARevealedSpoilerIsPlainText() {
        let (node, size) = self.makeNode(displayContentsUnderSpoilers: true)
        let points = self.probe(node, size: size)
        XCTAssertFalse(points.spoiler.isEmpty)
        XCTAssertFalse(points.spoiler.contains { node.concealedSpoilerContains($0) })
    }

    func testOutsideTheTextIsNoSpoiler() {
        let (node, size) = self.makeNode(displayContentsUnderSpoilers: false)
        XCTAssertFalse(node.concealedSpoilerContains(CGPoint(x: size.width + 50.0, y: size.height + 50.0)))
    }
}
