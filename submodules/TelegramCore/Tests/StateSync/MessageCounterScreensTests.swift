import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// Which screen contexts' counter keys are on screen (unread counters plan 5, Task 2, `MessageCounterScreens`; batch 6):
/// a context's keys once its screen reports itself shown and the show lasted, while the app is in the foreground; a hide
/// routed only once it has lasted; and every key on screen asked again (hidden and shown again) when a getDifference cycle
/// ends that began after one of them was asked, a show while offline counting as asked when the connection is back.
final class MessageCounterScreensTests: XCTestCase {
    private let queue = Queue(name: "MessageCounterScreensTests")
    private var routed: [(context: Int, keys: Set<MessageCounterKey>)] = []
    private let hideDelay = 0.2
    private let showDelay = 0.15
    private let recentlyAsked = 0.3

    private let a = MessageCounterKey(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(200)), threadId: nil, kind: .mention)
    private let b = MessageCounterKey(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201)), threadId: nil, kind: .reaction)

    private func makeScreens() -> MessageCounterScreens {
        return MessageCounterScreens(queue: self.queue, hideDelay: self.hideDelay, showDelay: self.showDelay, recentlyAsked: self.recentlyAsked, route: { [unowned self] context, keys in
            assert(self.queue.isCurrent())
            self.routed.append((context, keys))
        })
    }

    /// What was routed so far, read on the queue after everything sent before.
    private func log() -> [String] {
        var result: [String] = []
        self.queue.sync {
            result = self.routed.map { entry in
                "\(entry.context):" + entry.keys.map { $0 == self.a ? "a" : "b" }.sorted().joined(separator: ",")
            }
        }
        return result
    }

    private func wait(_ seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    /// The context's screen shown with `keys`, and the show lasted (`showDelay`), so its keys are routed.
    private func shown(_ screens: MessageCounterScreens, _ context: Int, _ keys: Set<MessageCounterKey>) {
        screens.setShown(context: context, isShown: true)
        screens.update(context: context, keys: keys)
        self.wait(self.showDelay + 0.1)
    }

    /// Batch 6: a context is hidden until its screen reports itself shown: one that never appears asks nothing, and no
    /// cycle's end asks it again.
    func testAContextIsNotRoutedBeforeItIsShown() {
        let screens = self.makeScreens()
        screens.update(context: 1, keys: [self.a])
        self.wait(self.showDelay + 0.1)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), [])
    }

    /// Batch 6: a show is routed once it has lasted.
    func testAShowIsRoutedOnceItHasLasted() {
        let screens = self.makeScreens()
        screens.setShown(context: 1, isShown: true)
        screens.update(context: 1, keys: [self.a])
        XCTAssertEqual(self.log(), [])
        self.wait(self.showDelay + 0.1)
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// Batch 6: a screen that comes back for less than the show's delay (a cancelled back swipe) asks nothing.
    func testAShowUndoneWithinItsDelayRoutesNothing() {
        let screens = self.makeScreens()
        self.shown(screens, 1, [self.a])
        screens.setShown(context: 1, isShown: false)
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
        screens.setShown(context: 1, isShown: true)
        self.wait(0.05)
        screens.setShown(context: 1, isShown: false)
        self.wait(self.showDelay + self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
    }

    /// Batch 6: a screen replacing another (a pushed chat over its chat list, both told at the transition's end) routes
    /// the keys they share before the other's leave, so they never leave the screen and are not asked again.
    func testAScreenReplacingAnotherRoutesTheSharedKeysBeforeTheOtherLeaves() {
        let screens = self.makeScreens()
        self.shown(screens, 1, [self.a, self.b])
        screens.setShown(context: 1, isShown: false)
        screens.setShown(context: 2, isShown: true)
        screens.update(context: 2, keys: [self.a])
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a,b", "2:a", "1:"])
    }

    /// Keys a shown screen changes (a scroll) are routed at once: the machine's arrival delay groups them.
    func testKeysAShownScreenChangesAreRoutedAtOnce() {
        let screens = self.makeScreens()
        self.shown(screens, 1, [self.a])
        screens.update(context: 1, keys: [self.a, self.b])
        XCTAssertEqual(self.log(), ["1:a", "1:a,b"])
    }

    func testKeysTheScreenEmptiesAreRoutedAtOnce() {
        let screens = self.makeScreens()
        self.shown(screens, 1, [self.a])
        screens.update(context: 1, keys: [])
        XCTAssertEqual(self.log(), ["1:a", "1:"])
    }

    func testAHideIsRoutedOnceItHasLasted() {
        let screens = self.makeScreens()
        self.shown(screens, 1, [self.a])
        screens.setShown(context: 1, isShown: false)
        XCTAssertEqual(self.log(), ["1:a"])
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
        screens.setShown(context: 1, isShown: true)
        self.wait(self.showDelay + 0.1)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// A screen that leaves the window and comes straight back (a reparent) asks nothing.
    func testAHideUndoneAtOnceRoutesNothing() {
        let screens = self.makeScreens()
        self.shown(screens, 1, [self.a])
        screens.setShown(context: 1, isShown: false)
        screens.setShown(context: 1, isShown: true)
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// A context that ends (its screen deallocated) is forgotten at once, hidden or not; one under its id again starts
    /// hidden.
    func testAnEndedContextIsForgotten() {
        let screens = self.makeScreens()
        self.shown(screens, 1, [self.a])
        screens.setShown(context: 1, isShown: false)
        screens.end(context: 1)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
        self.wait(self.hideDelay + 0.2)
        screens.update(context: 1, keys: [self.b])
        self.wait(self.showDelay + 0.1)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
    }

    func testTheBackgroundHidesAndTheForegroundShowsAgain() {
        let screens = self.makeScreens()
        screens.setInForeground(true)
        self.shown(screens, 1, [self.a])
        screens.setInForeground(false)
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
        screens.setInForeground(true)
        self.wait(self.showDelay + 0.1)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// An extension never reports the foreground: its shown contexts are routed.
    func testTheForegroundIsIgnoredUntilItIsFirstReported() {
        let screens = self.makeScreens()
        screens.setInForeground(false)
        self.shown(screens, 1, [self.a])
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// The launch's cycle (the manager starts updating) asks nothing again.
    func testTheLaunchCycleReAsksNothing() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        self.shown(screens, 1, [self.a])
        self.wait(self.recentlyAsked + 0.1)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// A cycle that began after the keys came on screen (a break: pushes without a pts may be lost) asks them again.
    func testACycleEndReAsksTheKeysOnScreenBeforeItBegan() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        self.shown(screens, 1, [self.a])
        self.shown(screens, 2, [self.a, self.b])
        self.wait(self.recentlyAsked + 0.1)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "2:a,b", "1:", "2:", "1:a", "2:a,b"])
    }

    /// Batch 6: one context asked long before the cycle is enough to ask every key on screen again, a context shown just
    /// before it included (its keys may be another context's too, which the union would otherwise keep from being asked).
    func testACycleEndReAsksEveryContextWhenOneWasAskedBefore() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        self.shown(screens, 1, [self.a])
        self.wait(self.recentlyAsked + 0.1)
        self.shown(screens, 2, [self.a, self.b])
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "2:a,b", "1:", "2:", "1:a", "2:a,b"])
    }

    /// Every context on screen came during the cycle or just before it began: asked after the break, nothing again.
    func testContextsShownDuringOrJustBeforeTheCycleAreNotReAsked() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        self.shown(screens, 1, [self.a])
        screens.setUpdating(true)
        self.shown(screens, 2, [self.b])
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "2:b"])
    }

    /// Batch 6: keys shown while offline are asked when the connection is back (the request waits for it), so the
    /// cycle that follows the connection does not ask them again, however long the connection took.
    func testAShowWhileOfflineIsNotReAskedByTheCycleAfterTheConnection() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        screens.setOnline(false)
        self.shown(screens, 1, [self.a])
        self.wait(self.recentlyAsked + 0.1)
        screens.setOnline(true)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// The foreground comes back while a cycle runs: asked once, by the foreground.
    func testAForegroundDuringACycleAsksOnce() {
        let screens = self.makeScreens()
        screens.setInForeground(true)
        screens.setUpdating(true)
        screens.setUpdating(false)
        self.shown(screens, 1, [self.a])
        screens.setInForeground(false)
        self.wait(self.hideDelay + 0.2)
        screens.setUpdating(true)
        screens.setInForeground(true)
        self.wait(self.showDelay + 0.1)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// The foreground comes back just before a cycle begins (a session reset after reconnecting): asked once.
    func testAForegroundJustBeforeACycleAsksOnce() {
        let screens = self.makeScreens()
        screens.setInForeground(true)
        screens.setUpdating(true)
        screens.setUpdating(false)
        self.shown(screens, 1, [self.a])
        screens.setInForeground(false)
        self.wait(self.hideDelay + 0.2)
        screens.setInForeground(true)
        self.wait(self.showDelay + 0.1)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// A context hidden when the cycle ends is not asked; it is when it comes back.
    func testAHiddenContextIsNotReAskedAtACycleEnd() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        self.shown(screens, 1, [self.a])
        self.wait(self.recentlyAsked + 0.1)
        screens.setShown(context: 1, isShown: false)
        self.wait(self.hideDelay + 0.2)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
    }
}
