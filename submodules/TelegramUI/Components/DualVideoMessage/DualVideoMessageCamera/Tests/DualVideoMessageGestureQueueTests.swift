import XCTest
import CoreGraphics
@testable import DualVideoMessageCamera

/// The chat's hold gesture can reach the screen before it is laid out (a lock requested before the press became a
/// recording locks it at presentation): what comes then waits, in order, and goes to the screen once it has a size.
final class DualVideoMessageGestureQueueTests: XCTestCase {
    func testKeepsOrder() {
        var queue = DualVideoMessageGestureQueue()
        queue.enqueue(.translation(CGPoint(x: 0.0, y: -20.0)))
        queue.enqueue(.lock)
        queue.enqueue(.stop)
        XCTAssertEqual(queue.drain(), [.translation(CGPoint(x: 0.0, y: -20.0)), .lock, .stop])
    }

    /// Locked, then let go, before the screen had a size: the lock comes first, so the release sends nothing (the screen
    /// takes a send only while the finger holds the recording).
    func testALockBeforeAReleaseStaysBeforeIt() {
        var queue = DualVideoMessageGestureQueue()
        queue.enqueue(.lock)
        queue.enqueue(.send)
        XCTAssertEqual(queue.drain(), [.lock, .send])
    }

    func testCoalescesTranslationsInARow() {
        var queue = DualVideoMessageGestureQueue()
        queue.enqueue(.translation(CGPoint(x: -10.0, y: 0.0)))
        queue.enqueue(.translation(CGPoint(x: -30.0, y: 0.0)))
        queue.enqueue(.cancelHeld)
        queue.enqueue(.translation(CGPoint(x: -40.0, y: 0.0)))
        XCTAssertEqual(queue.drain(), [.translation(CGPoint(x: -30.0, y: 0.0)), .cancelHeld, .translation(CGPoint(x: -40.0, y: 0.0))])
    }

    func testDrainEmptiesIt() {
        var queue = DualVideoMessageGestureQueue()
        queue.enqueue(.send)
        _ = queue.drain()
        XCTAssertEqual(queue.drain(), [])
    }
}
