import XCTest
import CoreGraphics
@testable import ProfileModel

/// When a tab asks for a rect to be visible (VoiceOver focus, a story the viewer returns to), the page pins the tabs
/// (report K §2, today's `ensurePaneRectVisible`).
final class ProfilePaneRectTests: XCTestCase {
    private let bounds = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)

    func test_rectPinning_outsideBounds() {
        // Inside the screen: nothing to do.
        XCTAssertFalse(profilePaneRectNeedsPinning(rectInScreen: CGRect(x: 10.0, y: 300.0, width: 120.0, height: 120.0), viewBounds: self.bounds))
        // Below or above the screen: pin.
        XCTAssertTrue(profilePaneRectNeedsPinning(rectInScreen: CGRect(x: 10.0, y: 900.0, width: 120.0, height: 120.0), viewBounds: self.bounds))
        XCTAssertTrue(profilePaneRectNeedsPinning(rectInScreen: CGRect(x: 10.0, y: 820.0, width: 120.0, height: 120.0), viewBounds: self.bounds))
        XCTAssertTrue(profilePaneRectNeedsPinning(rectInScreen: CGRect(x: 10.0, y: -40.0, width: 120.0, height: 120.0), viewBounds: self.bounds))
        // Sideways is never a reason (the tabs page horizontally): a 1000 pt margin on each side.
        XCTAssertFalse(profilePaneRectNeedsPinning(rectInScreen: CGRect(x: 600.0, y: 300.0, width: 120.0, height: 120.0), viewBounds: self.bounds))
        XCTAssertFalse(profilePaneRectNeedsPinning(rectInScreen: CGRect(x: -900.0, y: 300.0, width: 120.0, height: 120.0), viewBounds: self.bounds))
        XCTAssertTrue(profilePaneRectNeedsPinning(rectInScreen: CGRect(x: 1500.0, y: 300.0, width: 120.0, height: 120.0), viewBounds: self.bounds))
    }
}
