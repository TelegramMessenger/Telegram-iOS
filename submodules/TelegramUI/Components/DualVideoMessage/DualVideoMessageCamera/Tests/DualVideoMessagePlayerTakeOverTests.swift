import XCTest
@testable import DualVideoMessageCamera

/// A player that is ready takes over the preview only while it is the preview's current player.
@available(iOS 17.0, *)
final class DualVideoMessagePlayerTakeOverTests: XCTestCase {
    private func takesOver(current: Bool = true, shown: Bool = false, preview: Bool = true) -> Bool {
        return DualVideoMessageCameraController.takesOver(isCurrentPlayer: current, isPlayerShown: shown, isPreview: preview)
    }

    func testTheCurrentPlayerTakesOverTheFrozenPreview() {
        XCTAssertTrue(self.takesOver())
    }

    func testAnOldPlayerChangesNothing() {
        // Handed over by the safety net, then continued and a part under 0.3 s discarded: the new player is current.
        XCTAssertFalse(self.takesOver(current: false))
        // (Not even as the first to report in the preview, nor when shown already.)
        XCTAssertFalse(self.takesOver(current: false, shown: true, preview: true))
        XCTAssertFalse(self.takesOver(current: false, shown: false, preview: false))
    }

    func testOnlyOnceAndOnlyInThePreview() {
        XCTAssertFalse(self.takesOver(shown: true))
        XCTAssertFalse(self.takesOver(preview: false))
    }
}
