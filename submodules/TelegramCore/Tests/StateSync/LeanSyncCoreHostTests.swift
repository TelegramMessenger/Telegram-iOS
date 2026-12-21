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
        // A first launch's batch asks for the account's folders too (`messages.getDialogFilters`); none unless a test
        // scripts some (a one-shot answer goes first).
        self.server.always(Name.getDialogFilters, { _ in .result(StateSyncApi.dialogFilters()) })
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
            useLeanSyncCore: true,
            syncCoreVariant: StateSyncFixture.coreVariant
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

    // MARK: - M8a: a first launch is an account reset

    private var firstLaunchState: Api.updates.State {
        return StateSyncApi.state(pts: 300, qts: 7, date: self.baseDate, seq: 20)
    }

    /// The first launch's batch (M8b): getState, the root's page (`page`, or the held one) and an empty archive page, and
    /// every getDifference empty.
    private func scriptFirstLaunch(page: Api.messages.Dialogs?) {
        self.server.on(Name.getState, .result(self.firstLaunchState))
        if let page {
            self.server.on(Name.getDialogs, .result(page))
        } else {
            self.server.on(Name.getDialogs, .hold)
        }
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)) })
    }

    private func includedInChatList(_ peerId: PeerId) -> Bool {
        return (self.fixture.transaction { $0.getPeerChatListIndex(peerId) } ?? nil) != nil
    }

    /// M8a: a first launch (a record with no inner state) is an account reset that installs getState's whole state with
    /// the first page in one transaction. The page's channel takes its state from its dialog, so it is never polled from
    /// pts 1, and the chain polls once, from the installed state.
    func testAFirstLaunchInstallsTheWholeStateAndPageOneInOneTransaction() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: self.channelPage(pts: 70))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 70)) })
        self.makeStateManager()
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 300, qts: 7, date: self.baseDate + 5, seq: 20))
        let channel = StateSyncFixture.channelPeerId(301)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 70)
        XCTAssertTrue(self.includedInChatList(channel))
        let polls = self.server.requests.filter { $0.name == Name.getChannelDifference }
        XCTAssertFalse(polls.contains { $0.payload == self.channelDifferencePayload(channelId: 301, pts: 1) }, "log: \(self.server.requestNames)")
        let names = self.server.requestNames.filter { $0 != Name.getChannelDifference }
        XCTAssertEqual(names.first, Name.getState, "log: \(names)")
        XCTAssertEqual(names.filter { $0 == Name.getDifference }.count, 1, "log: \(names)")
        XCTAssertEqual(names.last, Name.getDifference, "log: \(names)")
    }

    /// Launch sync time, Part 2: a session reset during the first launch's batch is never counted as covered (the batch
    /// is no running poll): a poll from the installed state follows it, so nothing the reset may have lost is missed.
    func testAResetDuringTheFirstLaunchBatchIsFollowedByAPoll() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 70)) })
        self.makeStateManager()
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.server.pushSessionReset(pending: [Name.getDialogs, Name.getState])
        self.server.flush()
        self.managerQueueRoundTrip()
        let resetAt = self.server.requests.count
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.channelPage(pts: 70))))
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        let after = self.server.requests[resetAt...].map { $0.name }
        XCTAssertTrue(after.contains(Name.getDifference), "no poll after the reset: \(self.server.requestNames)")
    }

    /// M8a, Review Focus 1: a manager released while the first-launch reset's page is in flight writes nothing (the
    /// record keeps no inner state), and the next manager starts the first launch over with getState.
    func testAKillBeforeTheFirstLaunchResetCommitsLeavesAFreshStore() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        var manager: AccountStateManager? = self.makeManager()
        manager?.reset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.server.flush()
        weak var weakManager = manager
        manager = nil
        XCTAssertNil(weakManager)
        XCTAssertNil(self.fixture.accountState()?.state)

        self.scriptFirstLaunch(page: StateSyncApi.dialogs())
        self.makeStateManager()
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getState }.count, 2, "log: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 300, qts: 7, date: self.baseDate + 5, seq: 20))
    }

    /// M8a, Review Focus 2: a record with no inner state over a store that is not empty (an install that ran today's first
    /// launch partway: a chat stored, no state) lands what a reset leaves: the stored chat the page does not list is
    /// excluded, its history goes under a hole, and the state is installed.
    func testAFirstLaunchResetOverAStoreThatIsNotEmpty() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate, authorId: user, text: "stored")
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: self.channelPage(pts: 70))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 70)) })
        self.makeStateManager()
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        XCTAssertFalse(self.includedInChatList(user))
        XCTAssertTrue(self.fixture.holes(peerId: user).contains(10))
        XCTAssertTrue(self.includedInChatList(StateSyncFixture.channelPeerId(301)))
    }

    /// M8a, Review Focus 4: a first-launch reset that writes nothing (the record is gone by the time it writes) asks
    /// getState again only after the backoff (200 ms for the first miss), never at once.
    func testAFirstLaunchResetThatWritesNothingAsksGetStateAgainAfterTheBackoff() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.server.always(Name.getState, { _ in .result(self.firstLaunchState) })
        self.makeStateManager()
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.setState(UnauthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, contents: .empty))
        }
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(StateSyncApi.dialogs())))

        XCTAssertFalse(self.server.waitForRequest(Name.getState, count: 2, timeout: 0.15), "getState again before the backoff: \(self.server.requestNames)")
        XCTAssertTrue(self.server.waitForRequest(Name.getState, count: 2, timeout: 5.0), "no getState after the backoff: \(self.server.requestNames)")
        XCTAssertNil(self.fixture.accountState())
    }

    /// M8a, the guard: another writer stores a state while a first launch's page is in flight. The first launch's reset
    /// writes nothing, neither its page nor getState's older state, and the chain goes on from the state stored.
    func testAFirstLaunchResetLeavesAStateAnotherWriterStoredAlone() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.makeStateManager()
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.fixture.seedAccount(state: self.state(pts: 600, qts: 9, seq: 30))
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.channelPage(pts: 70))))
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 600)
        XCTAssertEqual(self.fixture.accountState()?.state?.qts, 9)
        let channel = StateSyncFixture.channelPeerId(301)
        XCTAssertFalse(self.includedInChatList(channel))
        XCTAssertNil(self.fixture.channelState(channel))
        let names = self.server.requestNames
        XCTAssertEqual(names.last, Name.getDifference, "log: \(names)")
        self.assertGetDifference(names.count - 1, pts: 600, date: self.baseDate, qts: 9)
    }

    /// M8a: the core path's differenceTooLong reset (`requiresInnerState`) writes nothing into a record without an inner
    /// state: no page and no pts, as the model's reset (a store without a state holds nothing).
    func testTheAccountResetWritesNothingIntoARecordWithoutAnInnerState() {
        self.fixture.seedAccount(state: nil)
        self.server.on(Name.getDialogs, .result(self.channelPage(pts: 70)))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: self.firstLaunchState)))
        let reset = _internal_resetAccountState(postbox: self.fixture.postbox, network: self.network,
            accountPeerId: StateSyncFixture.accountPeerId, pts: 500, requiresInnerState: true)
        XCTAssertNotNil(self.fixture.wait(reset |> map { _ in true } |> then(.single(true))))

        XCTAssertNil(self.fixture.accountState()?.state)
        let channel = StateSyncFixture.channelPeerId(301)
        XCTAssertFalse(self.includedInChatList(channel))
        XCTAssertNil(self.fixture.channelState(channel))
    }

    /// M8a, Review Focus 3: a push delivered while the first-launch reset's page is in flight commits nothing before the
    /// reset (the record keeps no inner state); its message is stored after it. The page lists the chat (a chat the
    /// reset leaves out asks for its dialog first, `messages.getPeerDialogs`, as after any reset).
    func testAnAccountPushDuringAFirstLaunchCommitsNothingBeforeIt() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.makeStateManager()
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))

        self.server.push(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 301, date: self.baseDate + 2))
        self.managerQueueRoundTrip()
        XCTAssertNil(self.fixture.accountState()?.state)
        XCTAssertNil(self.fixture.message(self.messageId(user, 101)))

        let page = StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 100)],
            messages: [StateSyncApi.privateMessage(id: 100, peerUserId: 200, fromUserId: 200, date: self.baseDate)],
            users: [StateSyncApi.user(id: 200)])
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(page)))
        self.waitForNotification(of: self.messageId(user, 101))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 301)
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
    }

    // MARK: - M8b: the first launch is one batch

    /// The batch's answers (getState, then the root's page and the archive's, as the batch sends them, and the folders),
    /// and every getDifference empty.
    private func scriptBatch(pts: Int32 = 300, root: Api.messages.Dialogs, archive: ScriptedAnswer = .result(StateSyncApi.dialogs()), folders: ScriptedAnswer? = nil) {
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: pts, qts: 7, date: self.baseDate, seq: 20)))
        self.server.on(Name.getDialogs, .result(root))
        self.server.on(Name.getDialogs, archive)
        if let folders {
            self.server.on(Name.getDialogFilters, folders)
        }
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)) })
    }

    private func runFirstLaunch() {
        self.makeStateManager()
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
    }

    /// The requests before the first poll after the write (the account's getDifference, a channel's).
    private var requestsBeforeTheFirstPoll: [ScriptedRequest] {
        return Array(self.server.requests.prefix(while: { $0.name != Name.getDifference && $0.name != Name.getChannelDifference }))
    }

    private func userDialogsPage(pinned: [Int64], unpinned: [Int64]) -> Api.messages.Dialogs {
        let ids = pinned + unpinned
        return StateSyncApi.dialogs(
            dialogs: ids.map { id in StateSyncApi.dialog(peer: StateSyncApi.peerUser(id), topMessage: Int32(id), pinned: pinned.contains(id)) },
            messages: ids.map { id in StateSyncApi.privateMessage(id: Int32(id), peerUserId: id, fromUserId: id, date: self.baseDate - Int32(id)) },
            users: ids.map { id in StateSyncApi.user(id: id) })
    }

    /// M8b: a first launch sends one batch, getState and then the root's and the archive's top pages, each chained to the
    /// state (`invokeAfterMsg`), and the account's folders, unchained; nothing else before its write: no pinned chats'
    /// request, no topics' request.
    func testAFirstLaunchSendsOneBatch() {
        self.fixture.seedAccount(state: nil)
        self.scriptBatch(root: self.channelPage(pts: 70))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 70)) })
        self.runFirstLaunch()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        let batch = self.requestsBeforeTheFirstPoll
        XCTAssertEqual(batch.map(\.name), [Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters], "log: \(self.server.requestNames)")
        guard batch.count == 4 else {
            return
        }
        XCTAssertEqual(batch[1].payload, Api.functions.messages.getDialogs(flags: 1 << 1, folderId: 0, offsetDate: 0, offsetId: 0, offsetPeer: .inputPeerEmpty, limit: 50, hash: 0).1.makeData(), "the root's top page (folder_id 0, the main list), pinned chats included")
        XCTAssertEqual(batch[2].payload, Api.functions.messages.getDialogs(flags: 1 << 1, folderId: 1, offsetDate: 0, offsetId: 0, offsetPeer: .inputPeerEmpty, limit: 32, hash: 0).1.makeData(), "the archive's top page (folder_id is flags.1)")
        XCTAssertFalse(batch[0].chained)
        XCTAssertTrue(batch[1].chained && batch[2].chained, "the pages are not chained to the state")
        XCTAssertFalse(batch[3].chained, "the folders depend on nothing")
        XCTAssertFalse(self.server.requestNames.contains(Name.getPinnedDialogs), "log: \(self.server.requestNames)")
    }

    private func storedFolders() -> ChatListFiltersState? {
        return self.fixture.transaction { $0.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self) } ?? nil
    }

    /// The owner (2026-11-10): "First load the folder tabs in that batch". The batch's folders are stored with its page
    /// and state, as the folders' sync stores an answer into a store that never synced them (the server's folders, and
    /// the same as the stored base), so the chat list's folder tabs show with its first page.
    func testAFirstLaunchStoresTheBatchsFolders() {
        self.fixture.seedAccount(state: nil)
        let apiFolders: [Api.DialogFilter] = [.dialogFilterDefault, StateSyncApi.contactsFolder(id: 2, title: "Work")]
        self.scriptBatch(root: StateSyncApi.dialogs(), folders: .result(StateSyncApi.dialogFilters(tags: true, folders: apiFolders)))
        self.runFirstLaunch()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        let expected = apiFolders.map(ChatListFilter.init(apiFilter:))
        let stored = self.storedFolders()
        XCTAssertEqual(stored?.filters, expected)
        XCTAssertEqual(stored?.remoteFilters, expected)
        XCTAssertEqual(stored?.displayTags, true)
        XCTAssertEqual(stored?.remoteDisplayTags, true)
        XCTAssertEqual(self.requestsBeforeTheFirstPoll.filter { $0.name == Name.getDialogFilters }.count, 1, "log: \(self.server.requestNames)")
    }

    /// A store that synced its folders already keeps them: the folders' sync merges the server's later, against its base.
    func testAFirstLaunchKeepsFoldersTheStoreSynced() {
        self.fixture.seedAccount(state: nil)
        let synced = ChatListFilter(apiFilter: StateSyncApi.contactsFolder(id: 3, title: "Mine"))
        self.fixture.transaction { transaction -> Void in
            let _ = updateChatListFiltersState(transaction: transaction, { state in
                var state = state
                state.filters = [synced]
                state.remoteFilters = [synced]
                return state
            })
        }
        self.scriptBatch(root: StateSyncApi.dialogs(), folders: .result(StateSyncApi.dialogFilters(folders: [StateSyncApi.contactsFolder(id: 2, title: "Work")])))
        self.runFirstLaunch()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        XCTAssertEqual(self.storedFolders()?.filters, [synced])
        XCTAssertEqual(self.storedFolders()?.remoteFilters, [synced])
    }

    /// The folders' error commits the page without them; the folders' sync asks for them later.
    func testAFoldersErrorCommitsThePageWithoutFolders() {
        self.fixture.seedAccount(state: nil)
        self.scriptBatch(root: StateSyncApi.dialogs(), folders: .error(code: 400, text: "METHOD_INVALID"))
        self.runFirstLaunch()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        XCTAssertNil(self.storedFolders()?.remoteFilters, "folders stored from an error")
    }

    /// M8b: the root's pinned chats come from its answer, in the answer's order (the dialogs' `pinned` flag): no
    /// getPinnedDialogs.
    func testPinsComeFromTheRootAnswer() {
        self.fixture.seedAccount(state: nil)
        self.scriptBatch(root: self.userDialogsPage(pinned: [202, 201], unpinned: [203]))
        self.runFirstLaunch()

        let pinned = self.fixture.transaction { $0.getPinnedItemIds(groupId: .root) } ?? []
        XCTAssertEqual(pinned, [.peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(202))), .peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201)))])
        for id: Int64 in [201, 202, 203] {
            XCTAssertTrue(self.includedInChatList(PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))), "\(id) not included")
        }
        XCTAssertFalse(self.server.requestNames.contains(Name.getPinnedDialogs))
    }

    /// M8b, Review Focus 2: the batch's getState went out again after the root page's send, which names its first send
    /// (the server may have run the state that answered after the page): nothing of that batch is written, and the batch
    /// goes again after the backoff.
    func testAPageChainedToAnEarlierSendOfTheStateIsNotWritten() {
        self.fixture.seedAccount(state: nil)
        self.server.answerAsResent(Name.getState)
        self.server.answerChainedToEarlierSend(Name.getDialogs)
        self.scriptBatch(pts: 300, root: StateSyncApi.dialogs())
        self.scriptBatch(pts: 310, root: StateSyncApi.dialogs())
        self.runFirstLaunch()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getState }.count, 2, "log: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 310)
    }

    /// A transport restart sent the whole batch again, each page chained to the state's new send (Simulator A with legacy transport):
    /// the batch is written, without a second one.
    func testABatchSentAgainWholeIsWritten() {
        self.fixture.seedAccount(state: nil)
        self.server.answerAsResent(Name.getState)
        self.server.answerAsResent(Name.getDialogs)
        self.server.answerAsResent(Name.getDialogs)
        self.scriptBatch(pts: 300, root: StateSyncApi.dialogs())
        self.scriptBatch(pts: 310, root: StateSyncApi.dialogs())
        self.runFirstLaunch()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getState }.count, 1, "log: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
    }

    /// M8b, Review Focus 1: a page sent without `invokeAfterMsg` (its getState held back) may have been computed before
    /// the state: nothing of that batch is written, and the batch goes again after the backoff.
    func testAnUnchainedPageIsNotWritten() {
        self.fixture.seedAccount(state: nil)
        self.server.answerUnchained(Name.getDialogs)
        self.scriptBatch(pts: 300, root: StateSyncApi.dialogs())
        self.scriptBatch(pts: 310, root: StateSyncApi.dialogs())
        self.runFirstLaunch()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getState }.count, 2, "log: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 310)
    }

    /// M8b, Review Focus 3: the archive answers a definite error (no folder): the write proceeds with an empty archive
    /// page, the archive's hole at its top, and the archive is not asked again before the write.
    func testAnArchiveErrorWritesAnEmptyArchivePage() {
        self.fixture.seedAccount(state: nil)
        self.scriptBatch(root: self.channelPage(pts: 70), archive: .error(code: 400, text: "FOLDER_ID_INVALID"))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 70)) })
        self.runFirstLaunch()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        XCTAssertTrue(self.includedInChatList(StateSyncFixture.channelPeerId(301)))
        let archiveHoles = self.fixture.transaction { $0.allChatListHoles(groupId: Namespaces.PeerGroup.archive) } ?? []
        XCTAssertFalse(archiveHoles.isEmpty, "no hole at the archive's top")
        XCTAssertEqual(self.requestsBeforeTheFirstPoll.map(\.name), [Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters], "log: \(self.server.requestNames)")
    }

    /// M8b, Review Focus 5: a forum on page 1 whose topic the answer does not carry in full. The page is written without
    /// waiting for the topic (no getForumTopicsByID before the write; the follow-ups' request, unanswered here, comes
    /// after it); the topic is a follow-up registered in the write's transaction (`pendingForumThreadInfos`), which the
    /// follow-ups' machine asks once the first state starts it (A8).
    func testAForumTopicIsAFollowUp() {
        self.fixture.seedAccount(state: nil)
        let forum: Api.Chat = .channel(.init(flags: (1 << 8) | (1 << 13) | (1 << 30), flags2: 0, id: 420, accessHash: 1, title: "F420", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
        let header: Api.MessageReplyHeader = .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: 7, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
        let message: Api.Message = .message(.init(flags: (1 << 3) | (1 << 8), flags2: 0, id: 40, fromId: StateSyncApi.peerUser(205), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(420), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: header, date: self.baseDate, message: "in topic 7", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        let page = StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(420), topMessage: 40, pts: 70)],
            messages: [message], chats: [forum], users: [StateSyncApi.user(id: 205)])
        self.scriptBatch(root: page)
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 70)) })
        self.runFirstLaunch()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        XCTAssertNotNil(self.fixture.message(MessageId(peerId: StateSyncFixture.channelPeerId(420), namespace: Namespaces.Message.Cloud, id: 40)))
        let names = self.server.requestNames
        XCTAssertEqual(Array(names.prefix(4)), [Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters], "log: \(names)")
        XCTAssertEqual(self.requestsBeforeTheFirstPoll.map(\.name).filter { $0 != "messages.getForumTopicsByID" }, [Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters], "log: \(names)")
        let pending = self.fixture.transaction { transaction in
            return transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items ?? []
        } ?? []
        XCTAssertEqual(pending.map { PeerAndBoundThreadId(peerId: PeerId($0.peerId), threadId: $0.threadId) }, [PeerAndBoundThreadId(peerId: StateSyncFixture.channelPeerId(420), threadId: 7)])
    }

    /// M8b: answers too old to store by the time the write runs (`FetchedAnswerAge`) write nothing, and the core sends
    /// the batch again; the host never fetches the page again itself.
    func testAStaleBatchIsSentAgain() {
        let maximum = FetchedAnswerAge.maximum
        self.addTeardownBlock {
            FetchedAnswerAge.maximum = maximum
        }
        FetchedAnswerAge.maximum = -1.0
        self.fixture.seedAccount(state: nil)
        self.scriptBatch(root: StateSyncApi.dialogs())
        self.server.on(Name.getState, .hold)
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.makeStateManager()
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getState, count: 2), "log: \(self.server.requestNames)")
        XCTAssertNil(self.fixture.accountState()?.state, "the stale batch was written")
        FetchedAnswerAge.maximum = maximum
        XCTAssertTrue(self.server.release(Name.getState, with: .result(self.firstLaunchState)))
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 300)
        XCTAssertEqual(self.requestsBeforeTheFirstPoll.map(\.name), [Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters, Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters], "log: \(self.server.requestNames)")
    }

    // MARK: - M8a: the other machines start at the first state

    private func seededRootHole() -> ChatListHole? {
        return (self.fixture.transaction { $0.allChatListHoles(groupId: .root) } ?? []).max(by: { $0.index < $1.index })
    }

    /// M8a: nothing but the account machine sends before the first state. A fresh login (whose store holds the seeded
    /// root chat-list hole) with a chat-list view on that hole and a channel push during the reset's fetch: before the
    /// reset's commit the only requests are getState and the reset's page; the shown hole waits for the others to start,
    /// and the push is dropped, so no channel is polled from pts 1.
    func testNothingButTheAccountSendsBeforeTheFirstState() {
        self.fixture.seedAccount(state: nil)
        let seeded = self.seededRootHole()
        XCTAssertNotNil(seeded, "a fresh store holds no root chat-list hole")
        self.scriptFirstLaunch(page: nil)
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 51)) })
        self.makeStateManager()
        self.fixture.resetStateManager()
        if let seeded {
            self.stateManager.showChatListHoles([ChatListHolesEntry(groupId: .root, hole: seeded)])
        }
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        let post = StateSyncApi.channelPost(id: 21, channelId: 301, date: self.baseDate + 2)
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(post, pts: 51)], users: [],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")], date: self.baseDate + 2, seq: 0))
        self.managerQueueRoundTrip()
        Thread.sleep(forTimeInterval: 0.3)
        self.managerQueueRoundTrip()

        let names = self.server.requestNames
        XCTAssertTrue(names.allSatisfy { [Name.getState, Name.getDialogs, Name.getDialogFilters].contains($0) }, "log: \(names)")
        XCTAssertEqual(names.filter { $0 == Name.getDialogs }.count, 2, "the shown hole was filled before the first state: \(names)")
        XCTAssertNil(self.fixture.accountState()?.state)
    }

    /// Unread counters plan 3: a counter key shown before the first state is not asked (the counters machine starts with
    /// the others, at the first state).
    func testNoCounterIsAskedBeforeTheFirstState() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.makeStateManager()
        self.fixture.resetStateManager()
        let user = self.seedUserChat(200)
        self.stateManager.showMessageCounters(context: 1, keys: [MessageCounterKey(peerId: user, threadId: nil, kind: .mention)])
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.managerQueueRoundTrip()
        Thread.sleep(forTimeInterval: 1.2)
        self.managerQueueRoundTrip()

        let names = self.server.requestNames
        XCTAssertFalse(names.contains("messages.getPeerDialogs"), "a counter was asked before the first state: \(names)")
        XCTAssertNil(self.fixture.accountState()?.state)
    }

    /// M8a: once the first launch's write stores a state the other machines start, and the hole below page one, which
    /// the view now shows, is requested.
    func testTheShownHoleIsFilledOnceTheOthersStart() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.makeStateManager()
        self.fixture.resetStateManager()
        if let seeded = self.seededRootHole() {
            self.stateManager.showChatListHoles([ChatListHolesEntry(groupId: .root, hole: seeded)])
        }
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        // A slice: the server has more, so the write leaves a hole below page one.
        let page = StateSyncApi.dialogsSlice(count: 500, dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 100)],
            messages: [StateSyncApi.privateMessage(id: 100, peerUserId: 200, fromUserId: 200, date: self.baseDate)],
            users: [StateSyncApi.user(id: 200)])
        self.server.on(Name.getDialogs, .hold)
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(page)))
        self.fixture.eventually { self.fixture.accountState()?.state != nil }
        guard let below = self.seededRootHole() else {
            XCTFail("no hole below page one")
            return
        }
        self.stateManager.showChatListHoles([ChatListHolesEntry(groupId: .root, hole: below)])

        // The hole below page one is asked, from page one's last dialog (top 100). The seeded hole is not asked again:
        // its want, kept from before the first state, is for a hole the write removed.
        let offsets = { () -> [Int32] in
            return self.server.requests.compactMap { request -> Int32? in
                if case let .getDialogs(_, _, offsetId, _, _) = decodeTruthRequest(name: request.name, payload: request.payload) {
                    return offsetId
                }
                return nil
            }
        }
        self.fixture.eventually { offsets().contains(100) }
        XCTAssertEqual(offsets(), [0, 0, 100], "getDialogs offsets: the batch's two top pages, then the hole below page one only")
    }

    /// M8a: a chat-list want kept from before the first state names a hole the first launch's write removed: it is not
    /// sent when the others start (the model's chat-list machine starts with no want at that write, and a want the store
    /// no longer has is unwanted), even when the view shows its new holes only after they started.
    func testAKeptWantOfAHoleTheWriteRemovedIsNotSent() {
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.makeStateManager()
        self.fixture.resetStateManager()
        guard let seeded = self.seededRootHole() else {
            XCTFail("no seeded root hole")
            return
        }
        self.stateManager.showChatListHoles([ChatListHolesEntry(groupId: .root, hole: seeded)])
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        let page = StateSyncApi.dialogsSlice(count: 500, dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 100)],
            messages: [StateSyncApi.privateMessage(id: 100, peerUserId: 200, fromUserId: 200, date: self.baseDate)],
            users: [StateSyncApi.user(id: 200)])
        self.server.on(Name.getDialogs, .hold)
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(page)))
        // The others start at the write, before the chain's getDifference.
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.drainOperationQueue()
        let topPages = self.server.requests.filter { request in
            if case let .getDialogs(folderId, _, offsetId, _, _) = decodeTruthRequest(name: request.name, payload: request.payload) {
                return offsetId == 0 && (folderId ?? 0) == 0
            }
            return false
        }
        XCTAssertEqual(topPages.count, 1, "the root's top page was asked again after the write: \(self.server.requestNames)")
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getPinnedDialogs }.count, 0)
    }

    /// M8a: a user's outbox change before the first state is kept, never dropped: it is sent once the others start.
    func testAnOutboxChangeBeforeTheFirstStateIsSentAfterIt() {
        let readMessageContents = "messages.readMessageContents"
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 1, timestamp: self.baseDate, authorId: user, text: "in 1")
        self.fixture.seedAccount(state: nil)
        self.scriptFirstLaunch(page: nil)
        self.server.always(readMessageContents, { _ in .result(Api.messages.AffectedMessages.affectedMessages(.init(pts: 300, ptsCount: 0))) })
        self.makeStateManager()
        self.fixture.resetStateManager()
        let loop = managedSynchronizeConsumeMessageContentOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager).start()
        self.addTeardownBlock {
            loop.dispose()
        }
        let _ = self.fixture.transaction { transaction -> Void in
            addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: [self.messageId(user, 1)])
        }
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.managerQueueRoundTrip()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(self.server.requestNames.contains(readMessageContents), "sent before the first state: \(self.server.requestNames)")

        let page = StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 1)],
            messages: [StateSyncApi.privateMessage(id: 1, peerUserId: 200, fromUserId: 200, date: self.baseDate)],
            users: [StateSyncApi.user(id: 200)])
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(page)))
        XCTAssertTrue(self.server.waitForRequest(readMessageContents), "the change was dropped: \(self.server.requestNames)")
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
