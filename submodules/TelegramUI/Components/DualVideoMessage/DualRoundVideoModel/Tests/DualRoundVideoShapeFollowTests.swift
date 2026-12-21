import XCTest
import DualRoundVideoModel

/// What follows the big circle's outline on its own display link (the progress bar under it, the dials) asks whether
/// the outline is still moving, and stops following when it isn't. That link's time can be a frame behind the moment a
/// shape is picked: a time before the pick's morph has to say "still moving", or the follower stops on the old shape.
final class DualRoundVideoShapeFollowTests: XCTestCase {
    private func animator() -> DualRoundVideoLayoutAnimator {
        let animator = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        animator.setShape(.heart, animated: false, at: 0.0)
        return animator
    }

    func testATimeJustBeforeAPickIsStillMovingInTheOldShape() {
        let animator = self.animator()
        animator.setShape(.hexagon, animated: true, at: 10.0)
        let before = animator.shape(at: 10.0 - 1.0 / 60.0)
        XCTAssertTrue(before.isMoving)
        XCTAssertEqual(before.profile, DualRoundVideoShape.heart.profile)
    }

    func testDuringTheMorphItMovesAndAfterItItRestsInTheNewShape() {
        let animator = self.animator()
        animator.setShape(.hexagon, animated: true, at: 10.0)
        XCTAssertTrue(animator.shape(at: 10.05).isMoving)
        let after = animator.shape(at: 15.0)
        XCTAssertFalse(after.isMoving)
        XCTAssertEqual(after.profile, DualRoundVideoShape.hexagon.profile)
    }

    func testWithNothingPickedItRests() {
        let animator = self.animator()
        let now = animator.shape(at: 5.0)
        XCTAssertFalse(now.isMoving)
        XCTAssertEqual(now.profile, DualRoundVideoShape.heart.profile)
    }

    func testATimeBeforeTheLatestOfTwoQuickPicksIsStillMoving() {
        let animator = self.animator()
        animator.setShape(.hexagon, animated: true, at: 10.0)
        animator.setShape(.squircle, animated: true, at: 10.1)
        XCTAssertTrue(animator.shape(at: 10.1 - 1.0 / 60.0).isMoving)
        XCTAssertEqual(animator.shape(at: 15.0).profile, DualRoundVideoShape.squircle.profile)
    }
}
