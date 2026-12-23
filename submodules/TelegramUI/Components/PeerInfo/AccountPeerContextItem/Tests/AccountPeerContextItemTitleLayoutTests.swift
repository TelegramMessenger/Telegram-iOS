import XCTest
import CoreGraphics
import AccountPeerContextItem

final class AccountPeerContextItemTitleLayoutTests: XCTestCase {
    private let origin = CGPoint(x: 60.0, y: 11.0)
    private let badgeSize = CGSize(width: 24.0, height: 24.0)
    
    func testNameThatFitsIsUnchangedAndUnmasked() {
        for isRTL in [false, true] {
            let layout = AccountPeerContextItemTitleLayout(textOrigin: self.origin, availableWidth: 200.0, textSize: CGSize(width: 120.0, height: 22.0), isRTL: isRTL, badgeSize: self.badgeSize)
            XCTAssertNil(layout.fade)
            XCTAssertEqual(layout.clipFrame, CGRect(x: 60.0, y: 11.0, width: 120.0, height: 22.0))
            XCTAssertEqual(layout.textFrame, CGRect(x: 0.0, y: 0.0, width: 120.0, height: 22.0))
            XCTAssertEqual(layout.badgeFrame, CGRect(x: 182.0, y: 10.0, width: 24.0, height: 24.0))
        }
    }
    
    func testNameExactlyFittingIsNotFaded() {
        let layout = AccountPeerContextItemTitleLayout(textOrigin: self.origin, availableWidth: 200.0, textSize: CGSize(width: 200.0, height: 22.0), isRTL: false, badgeSize: self.badgeSize)
        XCTAssertNil(layout.fade)
        XCTAssertEqual(layout.badgeFrame?.minX, 262.0)
    }
    
    func testLongNameFadesOutBeforeTheBadge() {
        let layout = AccountPeerContextItemTitleLayout(textOrigin: self.origin, availableWidth: 200.0, textSize: CGSize(width: 340.0, height: 22.0), isRTL: false, badgeSize: self.badgeSize)
        guard let fade = layout.fade, let badgeFrame = layout.badgeFrame else {
            XCTFail()
            return
        }
        // The badge stays where it is after the longest name that fits.
        XCTAssertEqual(badgeFrame, CGRect(x: 262.0, y: 10.0, width: 24.0, height: 24.0))
        // The text is laid out at full width from the start, clipped where the fade ends.
        XCTAssertEqual(layout.textFrame, CGRect(x: 0.0, y: 0.0, width: 340.0, height: 22.0))
        XCTAssertEqual(layout.clipFrame.minX, 60.0)
        XCTAssertEqual(layout.clipFrame.height, 22.0)
        XCTAssertEqual(fade.endX, layout.clipFrame.width)
        XCTAssertEqual(fade.endX - fade.startX, AccountPeerContextItemTitleLayout.fadeWidth)
        // The fade is fully transparent at the badge's leading edge, so nothing of the name shows next to the badge.
        XCTAssertEqual(layout.clipFrame.maxX, badgeFrame.minX)
        XCTAssertEqual(layout.clipFrame.minX + fade.startX, badgeFrame.minX - AccountPeerContextItemTitleLayout.fadeWidth)
    }
    
    func testLongNameWithoutBadgeFadesOutAtTheEndOfItsWidth() {
        let layout = AccountPeerContextItemTitleLayout(textOrigin: self.origin, availableWidth: 200.0, textSize: CGSize(width: 340.0, height: 22.0), isRTL: false, badgeSize: nil)
        XCTAssertNil(layout.badgeFrame)
        XCTAssertEqual(layout.clipFrame, CGRect(x: 60.0, y: 11.0, width: 200.0, height: 22.0))
        XCTAssertEqual(layout.fade, AccountPeerContextItemTitleLayout.Fade(startX: 200.0 - AccountPeerContextItemTitleLayout.fadeWidth, endX: 200.0))
    }
    
    func testLongRightToLeftNameKeepsItsStartAndFadesOutOnTheLeft() {
        let layout = AccountPeerContextItemTitleLayout(textOrigin: self.origin, availableWidth: 200.0, textSize: CGSize(width: 340.0, height: 22.0), isRTL: true, badgeSize: self.badgeSize)
        XCTAssertEqual(layout.badgeFrame, CGRect(x: 262.0, y: 10.0, width: 24.0, height: 24.0))
        XCTAssertEqual(layout.clipFrame, CGRect(x: 60.0, y: 11.0, width: 200.0, height: 22.0))
        // The text's right edge, where a right-to-left name starts, is at the clip's right edge, before the badge.
        XCTAssertEqual(layout.textFrame, CGRect(x: -140.0, y: 0.0, width: 340.0, height: 22.0))
        XCTAssertEqual(layout.fade, AccountPeerContextItemTitleLayout.Fade(startX: AccountPeerContextItemTitleLayout.fadeWidth, endX: 0.0))
    }
    
    func testNoRoomForTheNameHasNoFade() {
        for isRTL in [false, true] {
            let layout = AccountPeerContextItemTitleLayout(textOrigin: self.origin, availableWidth: -10.0, textSize: CGSize(width: 340.0, height: 22.0), isRTL: isRTL, badgeSize: nil)
            XCTAssertNil(layout.fade)
            XCTAssertEqual(layout.clipFrame.width, 0.0)
        }
    }
    
    func testFadeIsWideAndEasesOutToAlmostNothingBeforeItsEnd() {
        XCTAssertGreaterThanOrEqual(AccountPeerContextItemTitleLayout.fadeWidth, 28.0)
        XCTAssertLessThanOrEqual(AccountPeerContextItemTitleLayout.fadeWidth, 36.0)
        
        let locations = AccountPeerContextItemTitleLayout.fadeLocations
        let alphas = AccountPeerContextItemTitleLayout.fadeAlphas
        XCTAssertEqual(locations.count, alphas.count)
        XCTAssertEqual(locations.first, 0.0)
        XCTAssertEqual(locations.last, 1.0)
        XCTAssertEqual(alphas.first, 1.0)
        XCTAssertEqual(alphas.last, 0.0)
        for i in 1 ..< alphas.count {
            XCTAssertLessThan(alphas[i], alphas[i - 1])
        }
        // Steeper than a linear fade: the last quarter before the badge is almost invisible.
        XCTAssertEqual(AccountPeerContextItemTitleLayout.fadeAlpha(at: 0.75), 0.0625, accuracy: 0.0001)
        XCTAssertLessThan(AccountPeerContextItemTitleLayout.fadeAlpha(at: 0.5), 0.5)
    }
}
