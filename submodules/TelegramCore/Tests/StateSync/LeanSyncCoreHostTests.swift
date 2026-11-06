import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The core path's own tests (`AccountStateManager.init(…, useLeanSyncCore: true)`, the M2a plan's tasks 5 and 6): the
/// host and its executors, and what the plan's Review Focus names that no characterization test reaches. They run
/// only on `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`), where every other StateSync suite runs on the core
/// path too.
final class LeanSyncCoreHostTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    /// A manager the fixture does not keep, so the test holds its only reference.
    private func makeManager(shouldKeepOnlinePresence: Signal<Bool, NoError> = .single(false)) -> AccountStateManager {
        return AccountStateManager(
            accountPeerId: StateSyncFixture.accountPeerId,
            accountManager: self.fixture.accountManager,
            postbox: self.fixture.postbox,
            network: self.network,
            callSessionManager: nil,
            shouldKeepOnlinePresence: shouldKeepOnlinePresence,
            peerInputActivityManager: nil,
            auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(),
            ignoresShortSentMessages: false,
            gapWaitTimeout: StateSyncFixture.gapWaitTimeout,
            useLeanSyncCore: true
        )
    }

    // MARK: - Task 5: launch, the poll, the push path

    func testLaunchPollsOnceAndGoesIdle() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10))
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }

    func testInOrderPushAppliesWithoutARequest() {
        let user = self.seedUserChat(200)
        self.launchIdle()

        self.server.push(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 101, date: self.baseDate + 2))
        self.waitForNotification(of: self.messageId(user, 101))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    func testHoleAppliesPrefixThenPollsAfterGapWait() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(103, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 103, qts: 5, date: self.baseDate + 3, seq: 10)
        )))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200), pts: 101),
            StateSyncApi.updateNewMessage(self.incomingMessage(103, from: 200), pts: 103)
        ], date: self.baseDate + 2, seq: 0))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.waitForNotification(of: self.messageId(user, 103))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 101, date: self.baseDate + 1, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 103)
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101)], [self.messageId(user, 103)]])
    }

    /// Review Focus 4: errors other than AUTH_KEY_DUPLICATED are retried by the core (200 ms, then 400 ms), with the
    /// same request each time, and the cycle does not end until the answer comes.
    func testDifferenceErrorsAreRetriedByTheCore() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .error(code: 500, text: "X"))
        self.server.on(Name.getDifference, .error(code: 400, text: "SOMETHING_UNKNOWN"))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        XCTAssertEqual(self.isUpdating.values, [true], "the cycle ended on an error")
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference, Name.getDifference])
        for index in 0 ..< 3 {
            self.assertGetDifference(index, pts: 100, date: self.baseDate, qts: 5)
        }
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.fixture.accountState()?.state?.date, self.baseDate + 1)
    }

    /// A custom operation added while the launch's poll runs waits for the poll's chain, as the drain the other
    /// suites use relies on.
    func testDrainWaitsForTheQueue() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        let isUpdating = self.isUpdating!
        let updatingWhenRun = Atomic<[Bool?]>(value: [])
        let custom = self.fixture.observe(self.stateManager.addCustomOperation(Signal<Void, NoError> { subscriber in
            let _ = updatingWhenRun.modify { $0 + [isUpdating.values.last] }
            subscriber.putNext(Void())
            subscriber.putCompletion()
            return EmptyDisposable
        }))
        self.managerQueueRoundTrip()
        XCTAssertEqual(updatingWhenRun.with { $0 }, [], "the custom operation ran before the poll ended")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        let _ = custom.wait { $0.count == 1 }

        XCTAssertEqual(updatingWhenRun.with { $0 }, [false])
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    // MARK: - Task 6: the reset, the barrier, the foreground, teardown

    /// Review Focus 1: a manager released while its getDifference is held cancels the request, and the Postbox is
    /// released (the base class's tearDown checks it within `close()`'s 5 s).
    func testReleasingTheManagerMidPollReleasesThePostbox() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on(Name.getDifference, .hold)
        var manager: AccountStateManager? = self.makeManager()
        manager?.reset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.server.flush()
        XCTAssertEqual(self.server.heldNames, [Name.getDifference])

        weak var weakManager = manager
        manager = nil
        XCTAssertNil(weakManager)
        let deadline = Date().addingTimeInterval(5.0)
        while !self.server.heldNames.isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertEqual(self.server.heldNames, [], "the released manager's request is still held")
        XCTAssertEqual(self.server.cancelled, [0])
    }

    /// Review Focus 1, the reset: released while the second reset in a row waits out a 1 s backoff, the reset never
    /// runs (no second messages.getDialogs) and the Postbox is released.
    func testReleasingTheManagerDuringAResetBackoffReleasesThePostbox() {
        let originalDelay = AccountStateManager.consecutiveResetDelay
        self.addTeardownBlock {
            AccountStateManager.consecutiveResetDelay = originalDelay
        }
        AccountStateManager.consecutiveResetDelay = { n in
            return n >= 2 ? 1.0 : 0.0
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        let emptyPinnedDialogs = StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(emptyPinnedDialogs))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(emptyPinnedDialogs))

        var manager: AccountStateManager? = self.makeManager()
        manager?.reset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.server.flush()
        if let manager = manager {
            let _ = self.fixture.wait(manager.isUpdating |> take(1))
        }
        manager = nil

        XCTAssertFalse(self.server.waitForRequest(Name.getDialogs, count: 2, timeout: 1.5), "the reset ran after its manager was released: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 500)
    }

    /// Review Focus 2: idle at pts 100, another writer stores pts 105. A push that applies against the core's
    /// projection (106 with a count of 6) is not written on the store's 105 (its guard rejects it); the poll that
    /// follows asks from 105.
    func testPushAfterAnotherWriterIsRejectedThenPolls() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        self.writeBehindTheManager(pts: 105)
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))

        self.server.push(StateSyncApi.updateShortMessage(id: 106, userId: 200, pts: 106, ptsCount: 6, date: self.baseDate + 2))
        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 105, date: self.baseDate + 1, qts: 5)
        XCTAssertNil(self.fixture.message(self.messageId(user, 106)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 105)
    }

    /// Review Focus 2, the foreground: when `shouldKeepOnlinePresence` turns true the stored state is read, so the
    /// next push (106) applies on the store's 105 without a request.
    func testForegroundReadsTheStoredStateBeforeThePush() {
        let user = self.seedUserChat(200)
        let presence = ValuePromise<Bool>(false, ignoreRepeated: true)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager(shouldKeepOnlinePresence: presence.get())
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        self.writeBehindTheManager(pts: 105)

        presence.set(true)
        // The presence reaches the manager's queue, which starts the read; the read's transaction, then its hop back.
        self.managerQueueRoundTrip()
        let _ = self.fixture.transaction { _ in }
        self.managerQueueRoundTrip()

        self.server.push(StateSyncApi.updateShortMessage(id: 106, userId: 200, pts: 106, date: self.baseDate + 2))
        self.waitForNotification(of: self.messageId(user, 106))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDifference }, [Name.getDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 106)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 106)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Review Focus 3: the coordinator's context has nothing pending and ends inside `endDifferenceChain`, before the
    /// chain's end is answered. The launch's first answer names a channel nobody stores: its reset finds no peer, so
    /// the context it makes is empty, and the replay is refused (the channel is a missing peer), so the poll asks
    /// again. The second answer applies; the chain's end finds the empty context, and the chain's events are still
    /// delivered before the batch pushed during that poll.
    func testEmptyResetContextDeliversBeforeTheNextBatch() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(101, from: 200)],
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 999, pts: 60)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 2, seq: 10)
        )))
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))

        self.server.push(StateSyncApi.updateShortMessage(id: 102, userId: 200, pts: 102, date: self.baseDate + 3))
        self.server.flush()
        self.managerQueueRoundTrip()
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(101, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 2, seq: 10)
        ))))
        self.waitForNotification(of: self.messageId(user, 102))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDifference }, [Name.getDifference, Name.getDifference])
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101)], [self.messageId(user, 102)]])
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 102)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    // MARK: - M2b Task 6: M2a's deferred minors

    /// Deferred minor 2: a difference plan without its request's state (the test seam strips the first one's guard,
    /// a plan the machine never makes) is answered `rejected(found: nil)`: the poll asks again rather than waiting
    /// for an answer that never comes.
    func testACommitWithoutItsGuardIsRejectedNotDropped() {
        self.addTeardownBlock {
            AccountStateManager.syncCorePlanForTesting = nil
        }
        let differencePlans = Atomic<Int>(value: 0)
        AccountStateManager.syncCorePlanForTesting = { plan in
            var plan = plan
            if plan.origin == .difference && differencePlans.modify({ $0 + 1 }) == 1 {
                plan.`guard` = .unguarded
            }
            return plan
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Deferred minor 3: a stored seq of -1 crosses to the core and back as it is, so the difference's commit, guarded
    /// by the state the request was made from, finds the store's state and applies. Clamped to 0 it never matched:
    /// every commit was rejected and the poll asked again, with no end.
    func testANegativeStoredFieldIsCarriedAsIs() {
        self.fixture.seedAccount(state: self.state(pts: 100, seq: -1))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10))
    }

    /// Deferred minor 1: a secondary account (its presence never on) reads the stored state when the app comes to the
    /// foreground, as the primary does, so the next push (106) applies on the store's 105 without a request.
    func testASecondaryAccountReadsTheStoreOnForeground() {
        let user = self.seedUserChat(200)
        let foreground = ValuePromise<Bool>(false, ignoreRepeated: true)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager(shouldKeepOnlinePresence: .single(false), applicationInForeground: foreground.get())
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        self.writeBehindTheManager(pts: 105)

        foreground.set(true)
        // The foreground reaches the manager's queue, which starts the read; the read's transaction, then its hop back.
        self.managerQueueRoundTrip()
        let _ = self.fixture.transaction { _ in }
        self.managerQueueRoundTrip()

        self.server.push(StateSyncApi.updateShortMessage(id: 106, userId: 200, pts: 106, date: self.baseDate + 2))
        self.waitForNotification(of: self.messageId(user, 106))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDifference }, [Name.getDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 106)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 106)
    }

    // MARK: - M4 Task 7: the reset's page

    private func channelPage(pts: Int32) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(301), topMessage: 20, pts: pts)],
            messages: [StateSyncApi.channelPost(id: 20, channelId: 301, date: self.baseDate)],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])
    }

    /// M3's follow-up 4: a channel whose pts the reset's page moved is the channel machine's `storeChanged`, so it
    /// polls the channel from the new pts (the reset marks what is stored below it unverified, and skips its
    /// difference).
    func testAChannelTheResetMovedIsPolled() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(301, pts: 50, storedMessageId: 20)
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.on(Name.getDialogs, .result(self.channelPage(pts: 70)))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 500, date: self.baseDate, seq: 10))))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)) })
        self.server.on(Name.getChannelDifference, .hold)
        self.makeStateManager()
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 500)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 70)
        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifferenceEmpty(pts: 70))))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 70)
    }

    /// D-e: another writer (the notification extension) moves the stored pts past the reset's while the reset's page is
    /// in flight; the reset keeps the higher pts instead of lowering it (the old path writes the reset's).
    func testTheResetKeepsAHigherStoredPts() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 500, date: self.baseDate, seq: 10))))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)) })
        self.makeStateManager()
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.writeBehindTheManager(pts: 600)
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(StateSyncApi.dialogs())))
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 600)
    }

    // MARK: - M4 Task 8: the batch's snapshot

    /// M3's follow-up 2: a push whose channel post comes from a user that neither the store nor the push has applies
    /// its account part without a getDifference (the account batch's snapshot leaves the channel's updates out); the
    /// channel's own commit is the channel machine's.
    func testAPeerOnlyAChannelUpdateNamesDoesNotRejectTheAccountPart() {
        let user = self.seedUserChat(200)
        let _ = self.seedChannel(301, pts: 50, storedMessageId: 20)
        self.launchIdle()
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 51)) })
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 11)) })

        let post = StateSyncApi.channelPost(id: 21, channelId: 301, date: self.baseDate + 2, fromUserId: 999)
        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200, date: self.baseDate + 2), pts: 101),
            StateSyncApi.updateNewChannelMessage(post, pts: 51)
        ], users: [StateSyncApi.user(id: 200, firstName: "U200")], chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")], date: self.baseDate + 2, seq: 11))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDifference }.count, 1, "the account part was rejected: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101)
    }

    /// Another writer (the notification extension) moves the stored pts, keeping qts, date and seq.
    private func writeBehindTheManager(pts: Int32) {
        let _ = self.fixture.transaction { transaction -> Void in
            if let current = transaction.getState() as? AuthorizedAccountState, let inner = current.state {
                transaction.setState(current.changedState(AuthorizedAccountState.State(pts: pts, qts: inner.qts, date: inner.date, seq: inner.seq)))
            }
        }
    }
}
