import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// Which screen contexts' counter keys are on screen (unread counters plan 5, Task 2, `MessageCounterScreens`): a
/// context's keys while it is shown and the app is in the foreground, a hide routed only once it has lasted, and the keys
/// on screen asked again (hidden and shown again) when a getDifference cycle ends that began after they came on screen.
final class MessageCounterScreensTests: XCTestCase {
    private let queue = Queue(name: "MessageCounterScreensTests")
    private var routed: [(context: Int, keys: Set<MessageCounterKey>)] = []
    private let hideDelay = 0.2
    private let recentlyAsked = 0.3

    private let a = MessageCounterKey(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(200)), threadId: nil, kind: .mention)
    private let b = MessageCounterKey(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201)), threadId: nil, kind: .reaction)

    private func makeScreens() -> MessageCounterScreens {
        return MessageCounterScreens(queue: self.queue, hideDelay: self.hideDelay, recentlyAsked: self.recentlyAsked, route: { [unowned self] context, keys in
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

    func testAShownContextsKeysAreRouted() {
        let screens = self.makeScreens()
        screens.update(context: 1, keys: [self.a])
        XCTAssertEqual(self.log(), ["1:a"])
    }

    func testKeysTheScreenEmptiesAreRoutedAtOnce() {
        let screens = self.makeScreens()
        screens.update(context: 1, keys: [self.a])
        screens.update(context: 1, keys: [])
        XCTAssertEqual(self.log(), ["1:a", "1:"])
    }

    func testAHideIsRoutedOnceItHasLasted() {
        let screens = self.makeScreens()
        screens.update(context: 1, keys: [self.a])
        screens.setShown(context: 1, isShown: false)
        XCTAssertEqual(self.log(), ["1:a"])
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
        screens.setShown(context: 1, isShown: true)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// A screen that leaves the window and comes straight back (a cancelled back swipe, a reparent) asks nothing.
    func testAHideUndoneAtOnceRoutesNothing() {
        let screens = self.makeScreens()
        screens.update(context: 1, keys: [self.a])
        screens.setShown(context: 1, isShown: false)
        screens.setShown(context: 1, isShown: true)
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// A context that ends (its screen deallocated) is forgotten at once, hidden or not.
    func testAnEndedContextIsForgotten() {
        let screens = self.makeScreens()
        screens.update(context: 1, keys: [self.a])
        screens.setShown(context: 1, isShown: false)
        screens.end(context: 1)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
        self.wait(self.hideDelay + 0.2)
        screens.update(context: 1, keys: [self.b])
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:b"])
    }

    /// Keys a hidden context's screen updates are routed when it is shown again.
    func testAHiddenContextsKeysWaitUntilItIsShown() {
        let screens = self.makeScreens()
        screens.setShown(context: 1, isShown: false)
        screens.update(context: 1, keys: [self.a])
        XCTAssertEqual(self.log(), [])
        screens.setShown(context: 1, isShown: true)
        XCTAssertEqual(self.log(), ["1:a"])
    }

    func testTheBackgroundHidesAndTheForegroundShowsAgain() {
        let screens = self.makeScreens()
        screens.setInForeground(true)
        screens.update(context: 1, keys: [self.a])
        screens.setInForeground(false)
        self.wait(self.hideDelay + 0.2)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
        screens.setInForeground(true)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// An extension never reports the foreground: its contexts are routed as shown.
    func testTheForegroundIsIgnoredUntilItIsFirstReported() {
        let screens = self.makeScreens()
        screens.setInForeground(false)
        screens.update(context: 1, keys: [self.a])
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// The launch's cycle (the manager starts updating) asks nothing again.
    func testTheLaunchCycleReAsksNothing() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.update(context: 1, keys: [self.a])
        self.wait(self.recentlyAsked + 0.1)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a"])
    }

    /// A cycle that began after the keys came on screen (a break: pushes without a pts may be lost) asks them again.
    func testACycleEndReAsksTheKeysOnScreenBeforeItBegan() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        screens.update(context: 1, keys: [self.a])
        screens.update(context: 2, keys: [self.a, self.b])
        self.wait(self.recentlyAsked + 0.1)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "2:a,b", "1:", "2:", "1:a", "2:a,b"])
    }

    /// A context that came on screen during the cycle, or just before it began, was asked after the break.
    func testAContextShownDuringOrJustBeforeTheCycleIsNotReAsked() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        screens.update(context: 1, keys: [self.a])
        screens.setUpdating(true)
        screens.update(context: 2, keys: [self.b])
        self.wait(self.recentlyAsked + 0.1)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "2:b"])
    }

    /// The foreground comes back while a cycle runs: asked once, by the foreground.
    func testAForegroundDuringACycleAsksOnce() {
        let screens = self.makeScreens()
        screens.setInForeground(true)
        screens.setUpdating(true)
        screens.setUpdating(false)
        screens.update(context: 1, keys: [self.a])
        screens.setInForeground(false)
        self.wait(self.hideDelay + 0.2)
        screens.setUpdating(true)
        screens.setInForeground(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// The foreground comes back just before a cycle begins (a session reset after reconnecting): asked once.
    func testAForegroundJustBeforeACycleAsksOnce() {
        let screens = self.makeScreens()
        screens.setInForeground(true)
        screens.setUpdating(true)
        screens.setUpdating(false)
        screens.update(context: 1, keys: [self.a])
        screens.setInForeground(false)
        self.wait(self.hideDelay + 0.2)
        screens.setInForeground(true)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "1:", "1:a"])
    }

    /// A context hidden when the cycle ends is not asked; it is when it comes back.
    func testAHiddenContextIsNotReAskedAtACycleEnd() {
        let screens = self.makeScreens()
        screens.setUpdating(true)
        screens.setUpdating(false)
        screens.update(context: 1, keys: [self.a])
        self.wait(self.recentlyAsked + 0.1)
        screens.setShown(context: 1, isShown: false)
        self.wait(self.hideDelay + 0.2)
        screens.setUpdating(true)
        screens.setUpdating(false)
        XCTAssertEqual(self.log(), ["1:a", "1:"])
    }
}
