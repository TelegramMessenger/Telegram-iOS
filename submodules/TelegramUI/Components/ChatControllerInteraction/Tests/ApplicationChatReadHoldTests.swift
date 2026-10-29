import XCTest
import SwiftSignalKit
@testable import ChatControllerInteraction

final class ApplicationChatReadHoldTests: XCTestCase {
    private let queue = Queue()
    private let timeout: Double = 0.2
    // Checks are made well clear of the deadline, so a busy test runner oversleeping does not flip them.
    private let margin: Double = 0.3

    private final class Recorder {
        private let lock = NSLock()
        private var storage: [Bool] = []

        var values: [Bool] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.storage
        }

        func append(_ value: Bool) {
            self.lock.lock()
            self.storage.append(value)
            self.lock.unlock()
        }
    }

    private func makeHold() -> (ApplicationChatReadHold, Recorder, Disposable) {
        let hold = ApplicationChatReadHold(notificationOpenTimeout: self.timeout, queue: self.queue)
        let recorder = Recorder()
        let disposable = hold.isHeld.start(next: { value in
            recorder.append(value)
        })
        return (hold, recorder, disposable)
    }

    // Runs `f` on the hold's queue, then lets whatever it dispatched to that queue run too.
    private func onQueue(_ f: () -> Void) {
        self.queue.sync(f)
        self.queue.sync {}
    }

    private func wait(_ seconds: Double) {
        let expectation = self.expectation(description: "wait")
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: seconds + 2.0)
    }

    // Foregrounding without a notification: the chat on screen reads once the app is active, as before.
    func testPlainForegroundingReleasesOnceActive() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        self.onQueue { hold.willEnterForeground() }
        XCTAssertEqual(recorder.values, [false, true])
        self.onQueue { hold.didBecomeActive() }
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // The issue: a notification for another chat is tapped while the app comes back. The chat left open stays held
    // past activation, until the notification's chat has been opened.
    func testNotificationOpenHoldsPastActivationUntilItsNavigationIsDone() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        var open: Disposable?
        self.onQueue {
            hold.willEnterForeground()
            open = hold.beginNotificationOpen()
        }
        self.onQueue { hold.didBecomeActive() }
        XCTAssertEqual(recorder.values, [false, true])

        open?.dispose()
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // UIKit may hand over the response in the same main-queue turn as the activation, after it: it still holds.
    func testNotificationOpenDeliveredJustAfterActivationInTheSameTurnStillHolds() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        var open: Disposable?
        self.onQueue { hold.willEnterForeground() }
        self.onQueue {
            hold.didBecomeActive()
            open = hold.beginNotificationOpen()
        }
        XCTAssertEqual(recorder.values, [false, true])

        open?.dispose()
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // An open that never reports its end does not hold the chat's reads for good.
    func testNotificationOpenThatNeverEndsIsReleasedAfterTheTimeout() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        var open: Disposable?
        self.onQueue { open = hold.beginNotificationOpen() }
        XCTAssertEqual(recorder.values, [false, true])
        self.wait(self.timeout + self.margin)
        XCTAssertEqual(recorder.values, [false, true, false])

        // Ending it late changes nothing.
        open?.dispose()
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // An open whose disposable is dropped without being disposed is still ended by the timeout.
    func testNotificationOpenWhoseDisposableIsDroppedIsReleasedAfterTheTimeout() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        self.onQueue { let _ = hold.beginNotificationOpen() }
        XCTAssertEqual(recorder.values, [false, true])
        self.wait(self.timeout + self.margin)
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // A foreground entry that goes back to the background without becoming active does not hold the next one.
    func testBackgroundWithoutActivationClearsTheForegroundHold() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        self.onQueue { hold.willEnterForeground() }
        self.onQueue { hold.didEnterBackground() }
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // Going to the background mid-open ends only the foreground hold: the open still holds until it is done.
    func testBackgroundDuringNotificationOpenKeepsItHeld() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        var open: Disposable?
        self.onQueue {
            hold.willEnterForeground()
            open = hold.beginNotificationOpen()
        }
        self.onQueue { hold.didEnterBackground() }
        XCTAssertEqual(recorder.values, [false, true])

        open?.dispose()
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // Two opens in a row: reads stay held until both are done, and ending one twice does not end the other.
    func testOverlappingNotificationOpensHoldUntilBothAreDone() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        var first: Disposable?
        var second: Disposable?
        self.onQueue {
            first = hold.beginNotificationOpen()
            second = hold.beginNotificationOpen()
        }
        first?.dispose()
        first?.dispose()
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true])

        second?.dispose()
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // A notification opened while the app is already active holds only for its own navigation.
    func testNotificationOpenWhileActiveHoldsUntilDone() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        var open: Disposable?
        self.onQueue { open = hold.beginNotificationOpen() }
        XCTAssertEqual(recorder.values, [false, true])
        open?.dispose()
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true, false])
    }
}
