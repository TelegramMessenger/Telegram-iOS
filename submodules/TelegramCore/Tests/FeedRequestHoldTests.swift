import XCTest
@testable import TelegramCore

final class FeedRequestHoldTests: XCTestCase {
    func testUnheldKeepsNothing() {
        let hold = FeedRequestHold(isHeld: false)
        var ran = false
        let kept = hold.keepIfHeld {
            ran = true
        }
        XCTAssertFalse(kept)
        XCTAssertFalse(ran)
    }

    func testHeldKeepsRequestsUntilRelease() {
        let hold = FeedRequestHold(isHeld: true)
        var order: [Int] = []
        XCTAssertTrue(hold.keepIfHeld {
            order.append(1)
        })
        XCTAssertTrue(hold.keepIfHeld {
            order.append(2)
        })
        XCTAssertEqual(order, [])
        hold.release()
        XCTAssertEqual(order, [1, 2])
        XCTAssertFalse(hold.isHeld)
    }

    func testReleaseRunsKeptRequestsOnce() {
        let hold = FeedRequestHold(isHeld: true)
        var runs = 0
        let _ = hold.keepIfHeld {
            runs += 1
        }
        hold.release()
        hold.release()
        XCTAssertEqual(runs, 1)
    }

    func testRequestAfterReleaseRunsAtOnce() {
        let hold = FeedRequestHold(isHeld: true)
        hold.release()
        XCTAssertFalse(hold.keepIfHeld {})
    }

    func testRequestAskedWhileReleasingRunsAtOnce() {
        let hold = FeedRequestHold(isHeld: true)
        var secondWasKept: Bool?
        let _ = hold.keepIfHeld {
            secondWasKept = hold.keepIfHeld {}
        }
        hold.release()
        XCTAssertEqual(secondWasKept, false)
    }
}
