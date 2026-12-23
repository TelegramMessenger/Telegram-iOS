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

    private final class FakeChat: NotificationOpenHeldChat {
        let isOnScreenPromise = ValuePromise<Bool>(true, ignoreRepeated: true)
        var isOnScreenSignal: Signal<Bool, NoError> {
            return self.isOnScreenPromise.get()
        }
        private(set) var heldUpdates: [Bool] = []

        func setHeldByNotificationOpen(_ isHeld: Bool) {
            self.heldUpdates.append(isHeld)
        }

        deinit {
            self.isOnScreenPromise.set(false)
        }
    }

    private final class OtherScreen {
    }

    private func beginOpen(_ hold: ApplicationChatReadHold, chats: [FakeChat]) -> NotificationOpenChatReadHold {
        var open: NotificationOpenChatReadHold?
        self.onQueue { open = NotificationOpenChatReadHold(hold: hold, chats: chats) }
        return open!
    }

    // The issue's route: the open pushes another chat and reports at once, before that chat is ready. The chat left
    // open stays held until it has left the screen.
    func testOpenLandingOnANewScreenHoldsUntilTheChatOnScreenLeaves() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        let open = self.beginOpen(hold, chats: [chat])
        let pushed = OtherScreen()
        self.onQueue { open.landed(on: pushed) }
        XCTAssertEqual(recorder.values, [false, true])

        self.onQueue { chat.isOnScreenPromise.set(false) }
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // With two chats on screen (a split view), one leaving is not enough.
    func testOpenHoldsUntilEveryChatOnScreenHasLeft() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let first = FakeChat()
        let second = FakeChat()
        let _ = self.beginOpen(hold, chats: [first, second])
        self.onQueue { first.isOnScreenPromise.set(false) }
        XCTAssertEqual(recorder.values, [false, true])

        self.onQueue { second.isOnScreenPromise.set(false) }
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // The notification was for the chat on screen: it reads once the open lands on it.
    func testOpenLandingOnTheChatOnScreenReleasesIt() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        let open = self.beginOpen(hold, chats: [chat])
        XCTAssertEqual(recorder.values, [false, true])
        self.onQueue { open.landed(on: chat) }
        XCTAssertEqual(recorder.values, [false, true, false])
        withExtendedLifetime(chat) {}
    }

    // Nothing opened (no such peer): the chat on screen reads again.
    func testOpenThatOpensNothingReleases() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        let open = self.beginOpen(hold, chats: [chat])
        XCTAssertEqual(recorder.values, [false, true])
        self.onQueue { open.landed(on: nil) }
        XCTAssertEqual(recorder.values, [false, true, false])
        withExtendedLifetime(chat) {}
    }

    // The held chats are told the hold is on, and that it is over whichever way it ends, so a chat covered meanwhile
    // stops reading only while held.
    func testHeldChatsAreToldWhenTheHoldEnds() {
        let (hold, _, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let leaving = FakeChat()
        let staying = FakeChat()
        let _ = self.beginOpen(hold, chats: [leaving, staying])
        XCTAssertEqual(leaving.heldUpdates, [true])
        XCTAssertEqual(staying.heldUpdates, [true])
        self.onQueue {
            leaving.isOnScreenPromise.set(false)
            staying.isOnScreenPromise.set(false)
        }
        XCTAssertEqual(leaving.heldUpdates, [true, false])
        XCTAssertEqual(staying.heldUpdates, [true, false])

        let landed = FakeChat()
        let landedOpen = self.beginOpen(hold, chats: [landed])
        self.onQueue { landedOpen.landed(on: landed) }
        XCTAssertEqual(landed.heldUpdates, [true, false])
    }

    // The timeout tells them too.
    func testHeldChatsAreToldWhenTheHoldTimesOut() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        let open = self.beginOpen(hold, chats: [chat])
        self.wait(self.timeout + self.margin)
        self.onQueue {}
        XCTAssertEqual(recorder.values, [false, true, false])
        XCTAssertEqual(chat.heldUpdates, [true, false])
        withExtendedLifetime(open) {}
    }

    // A chat that a screen covers while held reports itself off screen (the chat does it, see
    // `ChatControllerImpl.setHeldByNotificationOpen`), and that ends the hold as leaving does.
    func testHeldChatCoveredOnBeginEndsTheHoldAtOnce() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        final class CoveredChat: NotificationOpenHeldChat {
            let isOnScreenPromise = ValuePromise<Bool>(true, ignoreRepeated: true)
            var isOnScreenSignal: Signal<Bool, NoError> {
                return self.isOnScreenPromise.get()
            }
            func setHeldByNotificationOpen(_ isHeld: Bool) {
                if isHeld {
                    self.isOnScreenPromise.set(false)
                }
            }
        }
        let chat = CoveredChat()
        var open: NotificationOpenChatReadHold?
        self.onQueue { open = NotificationOpenChatReadHold(hold: hold, chats: [chat]) }
        XCTAssertEqual(recorder.values, [false, true, false])
        withExtendedLifetime(open) {}
    }

    // A second tap's hold on the same chat begins before the first one is superseded: the chat is told twice, and the
    // first one's end must not count as the second's (the chat counts them).
    func testOverlappingOpensOnOneChatAreToldApart() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        let first = self.beginOpen(hold, chats: [chat])
        let second = self.beginOpen(hold, chats: [chat])
        self.onQueue { first.dispose() }
        XCTAssertEqual(chat.heldUpdates, [true, true, false])
        XCTAssertEqual(recorder.values, [false, true])

        self.onQueue { second.dispose() }
        XCTAssertEqual(chat.heldUpdates, [true, true, false, false])
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // A newer open supersedes this one.
    func testSupersededOpenReleases() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        let open = self.beginOpen(hold, chats: [chat])
        self.onQueue { open.dispose() }
        XCTAssertEqual(recorder.values, [false, true, false])
        withExtendedLifetime(chat) {}
    }

    // An open that is dropped (as the 777000 route keeps it unreported) still ends when the chat leaves.
    func testDroppedOpenStillEndsWhenTheChatLeaves() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        self.onQueue { let _ = NotificationOpenChatReadHold(hold: hold, chats: [chat]) }
        XCTAssertEqual(recorder.values, [false, true])

        self.onQueue { chat.isOnScreenPromise.set(false) }
        XCTAssertEqual(recorder.values, [false, true, false])
    }

    // A chat that goes away without leaving the screen first (an account switch tearing it down) ends the hold too.
    func testChatGoingAwayEndsTheHold() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        var chat: FakeChat? = FakeChat()
        let open = self.beginOpen(hold, chats: [chat!])
        XCTAssertEqual(recorder.values, [false, true])

        self.onQueue { chat = nil }
        XCTAssertEqual(recorder.values, [false, true, false])
        withExtendedLifetime(open) {}
    }

    // An open the chats never leave, nor report, is still bounded by the timeout.
    func testOpenTheChatNeverLeavesEndsAtTheTimeout() {
        let (hold, recorder, disposable) = self.makeHold()
        defer { disposable.dispose() }

        let chat = FakeChat()
        let open = self.beginOpen(hold, chats: [chat])
        self.onQueue { open.landed(on: OtherScreen()) }
        self.wait(self.timeout + self.margin)
        XCTAssertEqual(recorder.values, [false, true, false])
        withExtendedLifetime(chat) {}
    }
}
