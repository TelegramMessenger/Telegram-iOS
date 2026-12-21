import CoreGraphics
import XCTest
@testable import DualVideoMessageCamera

final class ReactionSignsTests: XCTestCase {
    /// 12 points round the middle of the mouth, (50, 30).
    private func ellipse(width: CGFloat, height: CGFloat) -> [CGPoint] {
        return (0 ..< 12).map { index in
            let angle = CGFloat(index) / 12.0 * 2.0 * .pi
            return CGPoint(x: 50.0 + cos(angle) * width / 2.0, y: 30.0 + sin(angle) * height / 2.0)
        }
    }

    /// An open round mouth was 🤯; it is nothing now, and not a laugh.
    func testRoundMouthIsNoSign() {
        let face = CGRect(x: 0.0, y: 0.0, width: 100.0, height: 100.0)
        let mouth = ReactionSigns.Mouth(face: face, outerLips: self.ellipse(width: 22.0, height: 24.0), innerLips: self.ellipse(width: 20.0, height: 18.0))
        XCTAssertNil(ReactionSigns.expression(mouth, restingWidth: 0.28))
    }
}
