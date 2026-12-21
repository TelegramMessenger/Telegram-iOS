import XCTest
@testable import DualVideoMessageCamera

/// Telegram's "play once" hint points at the island: where there is no island (a chat without "play once": Saved
/// Messages, a group, a bot), there is no hint, and none of the few it is shown is spent there.
@available(iOS 17.0, *)
final class DualVideoMessageViewOnceHintTests: XCTestCase {
    private func offers(islandShown: Bool = true, offered: Bool = false, isViewOnce: Bool = false, hintsShown: Int = 0, hasTooltip: Bool = false, isLocked: Bool = true, isPreview: Bool = false, dualHintPending: Bool = false) -> Bool {
        return DualVideoMessageCameraController.offersViewOnceHint(islandShown: islandShown, offered: offered, isViewOnce: isViewOnce, hintsShown: hintsShown, hasTooltip: hasTooltip, isLocked: isLocked, isPreview: isPreview, dualHintPending: dualHintPending)
    }

    func testNoIslandNoHint() {
        // (Seen in Saved Messages on the Duo simulator: locked, the Dual hint shown earlier in the launch.)
        XCTAssertFalse(self.offers(islandShown: false, isLocked: true))
        XCTAssertFalse(self.offers(islandShown: false, isLocked: false, isPreview: true))
    }

    func testWithTheIslandTheHintComesLockedAndInThePreview() {
        XCTAssertTrue(self.offers(isLocked: true))
        XCTAssertTrue(self.offers(isLocked: false, isPreview: true))
    }

    func testTheRestOfTheRuleHolds() {
        XCTAssertFalse(self.offers(offered: true))
        XCTAssertFalse(self.offers(isViewOnce: true))
        XCTAssertFalse(self.offers(hintsShown: 3))
        XCTAssertFalse(self.offers(hasTooltip: true))
        XCTAssertFalse(self.offers(isLocked: false, isPreview: false))
        XCTAssertFalse(self.offers(isLocked: true, dualHintPending: true))
        XCTAssertTrue(self.offers(isLocked: false, isPreview: true, dualHintPending: true))
    }
}
