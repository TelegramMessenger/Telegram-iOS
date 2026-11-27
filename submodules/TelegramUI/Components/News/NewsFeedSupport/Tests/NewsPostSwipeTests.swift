import XCTest
import CoreGraphics
@testable import NewsFeedSupport

final class NewsPostSwipeTests: XCTestCase {
    // MARK: options

    // A swipe from the left reveals Interesting, one from the right Not Interested: one option a side, so each side's
    // full swipe performs it (the control's primary is the left side's first option and the right side's last).
    func testInterestingIsOnTheLeftAndNotInterestedOnTheRight() {
        XCTAssertEqual(newsPostLeftSwipeActions, [.interesting])
        XCTAssertEqual(newsPostRightSwipeActions, [.notInterested])
    }

    // An option's key is the action's raw value; the row maps the key back, whichever side the option is on.
    func testActionsRoundTripThroughTheOptionKey() {
        let actions = newsPostLeftSwipeActions + newsPostRightSwipeActions
        for action in actions {
            XCTAssertEqual(NewsPostSwipeAction(rawValue: action.rawValue), action)
        }
        XCTAssertEqual(Set(actions.map(\.rawValue)).count, actions.count)
    }

    // A swipe is the row's from either edge zone; from the middle it is the tab bar's.
    func testARowRevealsOnlyFromItsEdgeZones() {
        // A 402 pt row: zones of 67 pt at each side.
        XCTAssertTrue(newsRowRevealAllowed(touchX: 10.0, width: 402.0))
        XCTAssertTrue(newsRowRevealAllowed(touchX: 67.0, width: 402.0))
        XCTAssertFalse(newsRowRevealAllowed(touchX: 68.0, width: 402.0))
        XCTAssertFalse(newsRowRevealAllowed(touchX: 201.0, width: 402.0))
        XCTAssertFalse(newsRowRevealAllowed(touchX: 334.0, width: 402.0))
        XCTAssertTrue(newsRowRevealAllowed(touchX: 335.0, width: 402.0))
        XCTAssertTrue(newsRowRevealAllowed(touchX: 400.0, width: 402.0))
    }

    // MARK: reveal zones

    // The chat list's folder pager edge width: width / 6, clamped to 22...80.
    func testRevealZoneIsTheChatListEdgeWidth() {
        XCTAssertEqual(newsRowRevealZoneWidth(width: 402.0), 67.0, accuracy: 0.0001)
        XCTAssertEqual(newsRowRevealZoneWidth(width: 320.0), 320.0 / 6.0, accuracy: 0.0001)
        XCTAssertEqual(newsRowRevealZoneWidth(width: 100.0), 22.0, accuracy: 0.0001)
        XCTAssertEqual(newsRowRevealZoneWidth(width: 1024.0), 80.0, accuracy: 0.0001)
    }

    // MARK: separators

    // The separator between two rows is the upper row's; it fades with the lower row's swipe surface.
    func testTheRowAboveAnOpenRowTakesItsSeparatorAlpha() {
        let alphas = newsSeparatorAlphasFromRowsBelow([3: 1.0, 4: 1.0, 5: 0.25, 6: 1.0])
        XCTAssertEqual(alphas, [3: 1.0, 4: 0.25, 5: 1.0, 6: 1.0])
    }

    // No loaded post row directly below (the last loaded row, or the interests block in between): fully shown.
    func testARowWithNoPostRowBelowKeepsItsSeparator() {
        let alphas = newsSeparatorAlphasFromRowsBelow([2: 1.0, 4: 0.0])
        XCTAssertEqual(alphas, [2: 1.0, 4: 1.0])
    }

    // Recomputed from scratch on every change: a row that was above the open row before an insertion recovers.
    func testRecomputingAfterTheOpenRowMovedRestoresTheOldNeighbour() {
        XCTAssertEqual(newsSeparatorAlphasFromRowsBelow([4: 1.0, 5: 0.0])[4], 0.0)
        XCTAssertEqual(newsSeparatorAlphasFromRowsBelow([4: 1.0, 5: 1.0, 6: 0.0])[4], 1.0)
    }
}
