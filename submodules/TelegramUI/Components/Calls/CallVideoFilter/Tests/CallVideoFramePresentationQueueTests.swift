import XCTest
@testable import CallVideoFilter

/// A screen share's frames reach the layer bunched (two hops to the main queue); a frame set over one that was never
/// on screen used to replace it. The rule: at most one new frame per display refresh, at most two waiting, in order.
final class CallVideoFramePresentationQueueTests: XCTestCase {
    private func makeQueue() -> CallVideoFramePresentationQueue<Int> {
        // Frames are numbers; a frame and its copy (the same picture set again) are equal numbers.
        return CallVideoFramePresentationQueue(isSameFrame: { $0 == $1 })
    }

    func testTheFirstFrameShowsAtOnce() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
    }

    func testAFrameAfterTheShownOneWasOnScreenShowsAtOnce() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        queue.shownFrameDrawn(at: 0)
        XCTAssertNil(queue.displayRefreshed(at: 0))
        XCTAssertEqual(queue.frameArrived(2, at: 0), 2)
        XCTAssertEqual(queue.waitedCount, 0)
    }

    func testAFrameArrivingBeforeTheShownOneIsDrawnWaitsForTheRefreshAfterTheDraw() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertNil(queue.displayRefreshed(at: 0))
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 2)
        XCTAssertEqual(queue.waitedCount, 1)
        XCTAssertEqual(queue.replacedCount, 0)
    }

    // Drawn in this refresh but not yet on screen: a second draw before the next refresh would replace it there.
    func testAFrameArrivingAfterTheDrawButBeforeTheNextRefreshWaits() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        queue.shownFrameDrawn(at: 0)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertEqual(queue.displayRefreshed(at: 0), 2)
    }

    func testAReleasedFrameIsShownAndTheNextOneWaitsForItsDraw() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 2)
        XCTAssertNil(queue.frameArrived(3, at: 0))
        XCTAssertNil(queue.displayRefreshed(at: 0))
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 3)
    }

    // A 60 fps share on a 60 Hz display: where the stream's and the display's phases cross, two frames land between
    // two refreshes. Both reach the screen, one per refresh, in order; none is replaced.
    func testTwoFramesWaitAndGoOnScreenInOrderOnePerRefresh() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertNil(queue.frameArrived(3, at: 0))
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 2)
        XCTAssertNil(queue.displayRefreshed(at: 0))
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 3)
        queue.shownFrameDrawn(at: 0)
        XCTAssertNil(queue.displayRefreshed(at: 0))
        XCTAssertEqual(queue.frameArrived(4, at: 0), 4)
        XCTAssertEqual(queue.replacedCount, 0)
        XCTAssertEqual(queue.waitedCount, 2)
    }

    // A third frame while two wait drops the oldest waiting one: the screen stays at most two frames behind.
    func testAtMostTwoFramesWaitAndANewerOneDropsTheOldest() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertNil(queue.frameArrived(3, at: 0))
        XCTAssertNil(queue.frameArrived(4, at: 0))
        XCTAssertEqual(queue.replacedCount, 1)
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 3)
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 4)
        queue.shownFrameDrawn(at: 0)
        XCTAssertNil(queue.displayRefreshed(at: 0))
        XCTAssertEqual(queue.waitedCount, 2)
    }

    // A hidden layer never draws: the waiting frame goes on screen anyway after a few refreshes, as before.
    func testAWaitingFrameIsReleasedWhenTheShownOneIsNeverDrawn() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        for _ in 1 ..< CallVideoFramePresentationQueue<Int>.maxRefreshesWaited {
            XCTAssertNil(queue.displayRefreshed(at: 0))
        }
        XCTAssertEqual(queue.displayRefreshed(at: 0), 2)
    }

    // The display link stops while the app is not active (SharedDisplayLinkDriver). Arrivals then move the frames on
    // by time, one behind, never frozen: the shown frame counts as on screen a refresh interval after its draw.
    func testWithoutRefreshesFramesGoOnScreenOnceARefreshIntervalPassedSinceTheDraw() {
        let interval = CallVideoFramePresentationQueue<Int>.refreshInterval
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        queue.shownFrameDrawn(at: 0.002)
        XCTAssertNil(queue.frameArrived(2, at: 0.002 + interval * 0.5))
        XCTAssertEqual(queue.frameArrived(3, at: 0.002 + interval * 1.5), 2)
        queue.shownFrameDrawn(at: 0.002 + interval * 1.6)
        XCTAssertEqual(queue.frameArrived(4, at: 0.002 + interval * 3.0), 3)
        XCTAssertEqual(queue.replacedCount, 0)
        XCTAssertEqual(queue.waitedCount, 2)
    }

    // Without refreshes and without draws, a waiting frame still goes on screen after the longest wait, the oldest
    // first.
    func testWithoutRefreshesAWaitingFrameIsReleasedAfterTheLongestWaitEvenUndrawn() {
        let longestWait = CallVideoFramePresentationQueue<Int>.refreshInterval * Double(CallVideoFramePresentationQueue<Int>.maxRefreshesWaited)
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0.010))
        XCTAssertNil(queue.frameArrived(3, at: 0.010 + longestWait * 0.5))
        XCTAssertEqual(queue.frameArrived(4, at: 0.010 + longestWait * 1.1), 2)
        XCTAssertEqual(queue.replacedCount, 0)
        XCTAssertEqual(queue.frameArrived(5, at: 0.010 + longestWait * 2.2), 3)
        XCTAssertEqual(queue.frameArrived(6, at: 0.010 + longestWait * 3.3), 4)
        XCTAssertEqual(queue.replacedCount, 0)
    }

    // A refresh soon after the draw (the next one) puts it on screen, however little time passed.
    func testARefreshRightAfterTheDrawReleasesTheWaitingFrame() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 1.0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 1.001))
        queue.shownFrameDrawn(at: 1.010)
        XCTAssertEqual(queue.displayRefreshed(at: 1.011), 2)
    }

    func testTheShownFrameSetAgainShowsAtOnceWithoutWaiting() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertEqual(queue.waitedCount, 0)
    }

    func testTheWaitingFrameSetAgainIsNotCountedAsReplaced() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertEqual(queue.replacedCount, 0)
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 2)
    }

    func testResetDropsTheWaitingFramesAndTheNextFrameShowsAtOnce() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertNil(queue.frameArrived(3, at: 0))
        queue.reset()
        XCTAssertNil(queue.displayRefreshed(at: 0))
        XCTAssertEqual(queue.frameArrived(3, at: 0), 3)
    }

    func testTakeCountsReturnsAndClearsTheCounts() {
        var queue = self.makeQueue()
        XCTAssertEqual(queue.frameArrived(1, at: 0), 1)
        XCTAssertNil(queue.frameArrived(2, at: 0))
        XCTAssertNil(queue.frameArrived(3, at: 0))
        XCTAssertNil(queue.frameArrived(4, at: 0))
        queue.shownFrameDrawn(at: 0)
        XCTAssertEqual(queue.displayRefreshed(at: 0), 3)
        let counts = queue.takeCounts()
        XCTAssertEqual(counts.waited, 1)
        XCTAssertEqual(counts.replaced, 1)
        XCTAssertEqual(queue.waitedCount, 0)
        XCTAssertEqual(queue.replacedCount, 0)
    }

    // Frames arriving evenly, one per refresh, never wait.
    func testEvenArrivalsNeverWait() {
        var queue = self.makeQueue()
        for frame in 1 ... 120 {
            XCTAssertEqual(queue.frameArrived(frame, at: 0), frame)
            queue.shownFrameDrawn(at: 0)
            XCTAssertNil(queue.displayRefreshed(at: 0))
        }
        XCTAssertEqual(queue.waitedCount, 0)
        XCTAssertEqual(queue.replacedCount, 0)
    }

    // Pairs arriving together every other refresh (the bunching seen on the simulator): every frame reaches the
    // screen, none replaced.
    func testPairsArrivingTogetherAreAllShown() {
        var queue = self.makeQueue()
        var shown: [Int] = []
        var frame = 0
        for _ in 0 ..< 60 {
            for _ in 0 ..< 2 {
                frame += 1
                if let next = queue.frameArrived(frame, at: 0) {
                    shown.append(next)
                }
            }
            queue.shownFrameDrawn(at: 0)
            if let next = queue.displayRefreshed(at: 0) {
                shown.append(next)
            }
            queue.shownFrameDrawn(at: 0)
            if let next = queue.displayRefreshed(at: 0) {
                shown.append(next)
            }
        }
        XCTAssertEqual(shown, Array(1 ... frame))
        XCTAssertEqual(queue.replacedCount, 0)
    }
}
