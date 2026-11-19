import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The notification extension's poll on the Lean sync core (`standalonePollDifference` on a core-path manager, the
/// M2b plan's Task 7): the extension's core (`.notificationExtension`) runs the whole chain in one poll, writes nothing
/// and starts no reset on differenceTooLong. Its channels (M3 Task 8): a difference's channels are reset by its channel
/// machine before the poll ends, a channel's notification polls on it (`standalonePollChannel`), and a channel's too
/// long is the channel's own. Only on `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreExtensionTests: StateSyncTestCase {
    override var fixtureProfile: StateSyncFixture.OpenProfile {
        return .notificationExtension
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    /// A slice, then the last difference: one poll asks for both (the extension's core pages the rest itself) and
    /// answers done, with the requests and the store of the old path's two polls (it answers false after the slice).
    func testOnePollCoversTheWholeChain() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            newMessages: [self.incomingMessage(101, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            intermediateState: StateSyncApi.state(pts: 150, qts: 6, date: self.baseDate + 10, seq: 11)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(102, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 200, qts: 7, date: self.baseDate + 20, seq: 12)
        )))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5)
        self.assertGetDifference(1, pts: 150, date: Int32.max, qts: 6)
        // The extension keeps the stored seq as well as the date (the truth server's drafts, B; owner, 2026-11-05: its
        // recommended fix, taken under the standing instruction): its date-max difference carries no update without pts.
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 200, qts: 7, date: self.baseDate, seq: 10))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 102)))
        XCTAssertEqual(self.notifiedMessageIds(), [])
        XCTAssertEqual(self.isUpdating.values, [true])
    }

    /// differenceTooLong ends the extension's poll as done: nothing is written and no reset is asked for (the app's
    /// next poll resets), as `extension_never_resets` says of the extension's core.
    func testExtensionTooLongEndsWithoutAReset() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertFalse(self.server.waitForRequest(Name.getDialogs, timeout: 0.5), "the extension asked for a reset: \(self.server.requestNames)")
        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true])
    }

    /// The extension's time budget ends a poll while a channel its difference named is being reset (getPeerDialogs
    /// held; M3 Task 8: the reset is the channel machine's, after the difference's commit): the reset is cancelled,
    /// the difference stays written, and the channel stays owed (`invalidatedChannels`) for the app's launch to reset.
    /// The next poll runs on a new core from the stored state.
    func testBudgetExpiryDuringAChannelResetLeavesItOwed() {
        let channel = self.seedChannel(306, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)

        let poll = self.stateManager.standalonePollDifference().start()
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        poll.dispose()
        let deadline = Date().addingTimeInterval(5.0)
        while self.server.cancelled.isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }

        XCTAssertEqual(self.server.cancelled, [1])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 101, qts: 5, seq: 10))
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.map { $0.peerId }, [channel])
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50)

        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 11)))
        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs, Name.getDifference])
        self.assertGetDifference(2, pts: 101, date: Int32.max, qts: 5)
        // The extension keeps the stored seq as well as the date (the truth server's drafts, B; owner, 2026-11-05: its
        // recommended fix, taken under the standing instruction): its date-max difference carries no update without pts.
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 101, qts: 5, seq: 10))
    }

    /// M2b's minor M5 (the owner, 2026-11-03: "Then do the deferred core items"): two runs share the extension's core
    /// (a channel's notification polls while the difference poll runs, each with its own time budget). The end of one
    /// run's budget does not tear the core down under the other: the other's request stays in flight, its answer
    /// commits and it completes once the core's channel work has settled (the ended run's poll, still on the core,
    /// included). The core goes with its last run.
    func testEndingOneRunLeavesTheOtherRunning() {
        let channel = self.seedChannel(309, pts: 50, storedMessageId: 10)
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getChannelDifference, .hold)
        self.server.on(Name.getDifference, .hold)

        let channelPoll = self.stateManager.standalonePollChannel(peerId: channel).start()
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        let result = Atomic<Bool?>(value: nil)
        let differencePoll = self.stateManager.standalonePollDifference().start(next: { value in
            let _ = result.swap(value)
        })
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        channelPoll.dispose()
        self.managerQueueRoundTrip()
        XCTAssertFalse(self.server.cancelled.contains(1), "the other run's request was cancelled with the core")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(101, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 10, seq: 11)
        ))))
        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 50, newMessages: []))))
        let deadline = Date().addingTimeInterval(3.0)
        while result.with({ $0 }) == nil && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(result.with { $0 }, true, "the other run did not complete")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        differencePoll.dispose()
    }

    /// A difference naming a channel too long: the extension's core resets the channel after the difference's commit
    /// (getPeerDialogs, guarded by the channel's state), and the poll answers once the reset has committed. The
    /// channel takes the dialog's pts with `invalidatedPts` at it, its record is cleared, and no event is delivered.
    func testDifferenceChannelIsResetBeforeThePollEnds() {
        let channel = self.seedChannel(308, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 308, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 308, title: "C308")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(308), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 308, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 308, title: "C308")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        )))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs])
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 60)
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 15)))
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 101, qts: 5, seq: 10))
        XCTAssertEqual(self.notifiedMessageIds(), [])
    }

    /// A channel's notification polls the channel on the extension's core (`standalonePollChannel`): one
    /// getChannelDifference from the stored pts, its answer committed guarded by the channel's state; no
    /// getDifference, no prebuilt replay.
    func testChannelPollCommitsOnTheExtensionsCore() {
        let channel = self.seedChannel(309, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        let post = StateSyncApi.channelPost(id: 11, channelId: 309, date: self.baseDate + 2)
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, newMessages: [post])))

        let _ = self.fixture.wait(self.stateManager.standalonePollChannel(peerId: channel) |> map { _ -> Void in } |> then(.single(Void())))

        XCTAssertEqual(self.server.requestNames, [Name.getChannelDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, seq: 10))
    }

    /// A channel poll answered too long is the channel's own (the dialog's pts, `invalidatedPts` at it, the top
    /// message), never an account reset; a failed poll is retried until it answers, within the poll.
    func testChannelTooLongIsTheChannelsAndAFailureIsRetried() {
        let channel = self.seedChannel(310, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getChannelDifference, .error(code: 500, text: "INTERNAL"))
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(310), topMessage: 20, pts: 90),
            messages: [StateSyncApi.channelPost(id: 20, channelId: 310, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 310, title: "C310")]
        )))

        let _ = self.fixture.wait(self.stateManager.standalonePollChannel(peerId: channel) |> map { _ -> Void in } |> then(.single(Void())))

        XCTAssertEqual(self.server.requestNames, [Name.getChannelDifference, Name.getChannelDifference])
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 90)
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 90)
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 20)))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, seq: 10))
        XCTAssertFalse(self.server.requestNames.contains(Name.getDialogs))
    }
}
