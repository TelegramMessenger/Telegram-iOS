import XCTest
import UIKit
import Display
@testable import DualVideoMessageCamera

/// The paywall's card: the designer's on a phone and a tablet, taller where a translation's text is, and clear of the
/// iPhone Duo's corner blocks and strip.
final class PaywallCardLayoutTests: XCTestCase {
    private func screen(_ width: CGFloat, _ height: CGFloat, top: CGFloat = 0.0, bottom: CGFloat = 0.0, left: CGFloat = 0.0, right: CGFloat = 0.0, isTablet: Bool = false, radii: CornerRadii = CornerRadii(uniform: 55.0), corners: ContainerViewLayoutCorners = .none) -> PaywallCardLayout.Screen {
        return PaywallCardLayout.Screen(size: CGSize(width: width, height: height), safeInsets: UIEdgeInsets(top: top, left: left, bottom: bottom, right: right), isTablet: isTablet, cornerRadii: radii, reservedCorners: corners)
    }

    private func check(_ screen: PaywallCardLayout.Screen, text: CGFloat, card: CGRect, media: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let layout = PaywallCardLayout.compute(screen, textHeight: text)
        XCTAssertEqual(layout.card, card, file: file, line: line)
        XCTAssertEqual(layout.media, media, file: file, line: line)
        XCTAssertEqual(layout.phoneScale, min(card.width, media) / 390.0, accuracy: 0.0001, file: file, line: line)
    }

    func testPhone() {
        self.check(self.screen(393.0, 852.0, top: 59.0), text: 44.0, card: CGRect(x: 6.0, y: 229.0, width: 381.0, height: 617.0), media: 381.0)
    }

    /// (8 pt lower than the designer's, so that the toast over it isn't against the screen's top.)
    func testSmallPhone() {
        self.check(self.screen(375.0, 667.0, top: 20.0), text: 44.0, card: CGRect(x: 6.0, y: 70.0, width: 363.0, height: 591.0), media: 355.0)
    }

    func testTablet() {
        self.check(self.screen(1024.0, 1366.0, top: 24.0, bottom: 20.0, isTablet: true), text: 44.0, card: CGRect(x: 170.0, y: 223.0, width: 683.0, height: 919.0), media: 683.0)
    }

    func testLongTextMakesTheCardTaller() {
        self.check(self.screen(393.0, 852.0, top: 59.0), text: 110.0, card: CGRect(x: 6.0, y: 185.0, width: 381.0, height: 661.0), media: 381.0)
    }

    func testLongTextOnASmallPhoneTakesItFromThePhone() {
        self.check(self.screen(375.0, 667.0, top: 20.0), text: 110.0, card: CGRect(x: 6.0, y: 70.0, width: 363.0, height: 591.0), media: 311.0)
    }

    func testDuoFoldedPortrait() {
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 170.0), bottomLeft: nil, bottomRight: nil)
        self.check(self.screen(466.0, 678.0, right: 84.0, corners: corners), text: 44.0, card: CGRect(x: 6.0, y: 180.0, width: 454.0, height: 492.0), media: 256.0)
    }

    func testDuoFoldedLandscape() {
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: nil, bottomRight: CGSize(width: 84.0, height: 82.0))
        self.check(self.screen(678.0, 466.0, right: 84.0, corners: corners), text: 44.0, card: CGRect(x: 84.0, y: 64.0, width: 510.0, height: 396.0), media: 160.0)
    }

    /// Unfolded, held sideways: the card would reach up to the screen's top and the toast over it would be off the screen.
    func testDuoUnfoldedLandscapeKeepsRoomForTheToast() {
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 120.0), bottomLeft: nil, bottomRight: nil)
        self.check(self.screen(951.0, 669.0, right: 84.0, corners: corners), text: 44.0, card: CGRect(x: 205.0, y: 70.0, width: 540.0, height: 593.0), media: 357.0)
    }

    func testDuoUnfoldedPortrait() {
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 134.0, height: 82.0), bottomLeft: nil, bottomRight: nil)
        self.check(self.screen(669.0, 951.0, top: 82.0, corners: corners), text: 44.0, card: CGRect(x: 64.0, y: 169.0, width: 540.0, height: 776.0), media: 540.0)
    }

    func testTabletHeldSidewaysKeepsRoomForTheToast() {
        self.check(self.screen(1133.0, 744.0, top: 24.0, bottom: 20.0, isTablet: true), text: 44.0, card: CGRect(x: 283.0, y: 70.0, width: 566.0, height: 604.0), media: 368.0)
    }

    /// The toast lies on the card's middle, and beside the folded Duo's status corner it keeps out of that.
    @available(iOS 17.0, *)
    func testToastKeepsClearOfACornerBlock() {
        let corners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 170.0), bottomLeft: nil, bottomRight: nil)
        let folded = self.screen(466.0, 678.0, right: 84.0, corners: corners)
        let card = PaywallCardLayout.compute(folded, textHeight: 44.0)
        XCTAssertEqual(card.toastLimits(folded), 12.0 ... 382.0)
        XCTAssertEqual(GlassToastView.centerX(card.card.midX, width: 307.0, within: 12.0 ... 382.0), 228.5)
        XCTAssertEqual(GlassToastView.centerX(card.card.midX, width: 280.0, within: 12.0 ... 382.0), 233.0)
        XCTAssertEqual(GlassToastView.centerX(card.card.midX, width: 370.0, within: 12.0 ... 382.0), 197.0)
        let left = self.screen(466.0, 678.0, left: 84.0, corners: ContainerViewLayoutCorners(topLeft: CGSize(width: 84.0, height: 170.0), topRight: nil, bottomLeft: nil, bottomRight: nil))
        XCTAssertEqual(PaywallCardLayout.compute(left, textHeight: 44.0).toastLimits(left), 84.0 ... 454.0)
        XCTAssertEqual(GlassToastView.centerX(233.0, width: 307.0, within: 84.0 ... 454.0), 237.5)
    }

    /// No corner block, or one that ends over the toast: 12 pt in from the sides, the designer's.
    func testToastElsewhere() {
        let phone = self.screen(393.0, 852.0, top: 59.0)
        XCTAssertEqual(PaywallCardLayout.compute(phone, textHeight: 44.0).toastLimits(phone), 12.0 ... 381.0)
        let unfolded = self.screen(669.0, 951.0, top: 82.0, corners: ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 134.0, height: 82.0), bottomLeft: nil, bottomRight: nil))
        XCTAssertEqual(PaywallCardLayout.compute(unfolded, textHeight: 44.0).toastLimits(unfolded), 12.0 ... 657.0)
    }

    /// Review: a title was one line, so a long translation was cut off. Its lines past the first push the description, the
    /// dots and the button down (past what a short description leaves room for), and the card grows by as much.
    func testLongTitlePushesWhatIsUnderItDown() {
        XCTAssertEqual(PaywallCardLayout.textHeight(title: 21.0, titleLine: 21.0, description: 44.0), 44.0)
        XCTAssertEqual(PaywallCardLayout.textHeight(title: 42.0, titleLine: 21.0, description: 66.0), 87.0)
        let phone = self.screen(440.0, 956.0, top: 62.0)
        let one = PaywallCardLayout.compute(phone, textHeight: 66.0)
        let two = PaywallCardLayout.compute(phone, textHeight: PaywallCardLayout.textHeight(title: 42.0, titleLine: 21.0, description: 66.0))
        XCTAssertEqual(two.card.height - one.card.height, 21.0)
        XCTAssertEqual(two.card.maxY, one.card.maxY)
    }

    /// Equal insets and no corner blocks: the designer's card, landscape too.
    func testEqualSideInsetsChangeNothing() {
        let plain = PaywallCardLayout.compute(self.screen(852.0, 393.0), textHeight: 44.0)
        let inset = PaywallCardLayout.compute(self.screen(852.0, 393.0, left: 59.0, right: 59.0), textHeight: 44.0)
        XCTAssertEqual(plain, inset)
    }

    func testCorners() {
        let round = PaywallCardLayout.compute(self.screen(393.0, 852.0, top: 59.0), textHeight: 44.0)
        XCTAssertEqual(round.topRadius, 36.5)
        XCTAssertEqual(round.bottomLeftRadius, 53.0)
        XCTAssertEqual(round.bottomRightRadius, 53.0)
        let square = PaywallCardLayout.compute(self.screen(375.0, 667.0, top: 20.0, radii: CornerRadii(uniform: 0.0)), textHeight: 44.0)
        XCTAssertEqual(square.bottomLeftRadius, 22.0)
        XCTAssertEqual(square.bottomRightRadius, 22.0)
        let tablet = PaywallCardLayout.compute(self.screen(1024.0, 1366.0, isTablet: true, radii: CornerRadii(uniform: 18.0)), textHeight: 44.0)
        XCTAssertEqual(tablet.topRadius, 38.0)
        XCTAssertEqual(tablet.bottomLeftRadius, 38.0)
        XCTAssertEqual(tablet.bottomRightRadius, 38.0)
        // (The folded Duo: 8 pt on the hinge's side, 59 outside.)
        let duo = PaywallCardLayout.compute(self.screen(466.0, 678.0, radii: CornerRadii(topLeft: 8.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 59.0)), textHeight: 44.0)
        XCTAssertEqual(duo.bottomLeftRadius, 2.0)
        XCTAssertEqual(duo.bottomRightRadius, 53.0)
    }
}
