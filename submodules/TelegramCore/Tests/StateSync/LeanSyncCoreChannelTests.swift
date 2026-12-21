import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The core path's channel resets (M3 Task 6): the channel machine resets the channels a difference names and the ones
/// the store owes, each guarded by its own channel's state and replayed `.verified`; `ChannelResetCoordinator` and its
/// unverified replay (C1) are off this path. Only on `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreChannelTests: StateSyncTestCase {
    private var policies = Atomic<[ReplayPolicy]>(value: [])

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        // The replay's observer is a debug build's (a release build of the tests, TelegramCoreBenchmarks', skips these).
        #if DEBUG
        try super.setUpWithError()
        let policies = self.policies
        FinalStateReplayer.replayPolicyObserverForTesting = { policy in
            let _ = policies.modify { $0 + [policy] }
        }
        #else
        throw XCTSkip("the replay's observer is a debug build's")
        #endif
    }

    override func tearDownWithError() throws {
        #if DEBUG
        FinalStateReplayer.replayPolicyObserverForTesting = nil
        #endif
        try super.tearDownWithError()
    }

    private func assertNoUnverifiedReplay(file: StaticString = #filePath, line: UInt = #line) {
        let policies = self.policies.with { $0 }
        XCTAssertFalse(policies.isEmpty, "no replay was observed", file: file, line: line)
        XCTAssertFalse(policies.contains(where: { if case .unverifiedChannelReset = $0 { return true } else { return false } }), "replayed \(policies)", file: file, line: line)
    }

    private func dialogs(topMessage: Int32, pts: Int32) -> Api.messages.PeerDialogs {
        return StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: topMessage, pts: pts)],
            messages: [StateSyncApi.channelPost(id: topMessage, channelId: 302, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )
    }

    /// A difference naming a channel too long: the channel is owed (`invalidatedChannels`) from the difference's own
    /// commit until its reset commits; the reset is the channel machine's getPeerDialogs, guarded by the channel's
    /// state and replayed `.verified`; the cycle ends with it, as the coordinator's context ended.
    func testDifferenceChannelResetIsGuardedAndVerified() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.fixture.eventually {
            return self.fixture.accountState()?.invalidatedChannels.map { $0.peerId } == [channel]
        }
        XCTAssertEqual(self.isUpdating.values, [true])

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.dialogs(topMessage: 15, pts: 60))))
        self.isUpdating.wait { $0 == [true, false] }
        self.waitForNotification(of: self.messageId(channel, 15))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs])
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
        XCTAssertEqual(self.fixture.channelState(self.channelPeer(302))?.pts, 60)
        XCTAssertEqual(self.fixture.channelState(self.channelPeer(302))?.invalidatedPts, 60)
        XCTAssertEqual(self.significantUpdates.values.count, 1)
        self.assertNoUnverifiedReplay()
    }

    /// A channel an earlier launch (or the old path) left owed is reset at the first launch, outside the poll's cycle,
    /// and its record is cleared when the reset commits.
    func testOwedChannelIsResetAtLaunch() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100), invalidatedChannels: [
            AuthorizedAccountState.InvalidatedChannel(peerId: channel, pts: nil, validityMarker: 1)
        ])
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.server.on(Name.getPeerDialogs, .result(self.dialogs(topMessage: 15, pts: 60)))
        self.fixture.resetStateManager()

        self.waitForNotification(of: self.messageId(channel, 15))
        self.drainOperationQueue()

        XCTAssertEqual(Set(self.server.requestNames), [Name.getDifference, Name.getPeerDialogs])
        XCTAssertEqual(self.server.requestNames.count, 2)
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
        self.assertNoUnverifiedReplay()
    }

    /// M3's follow-up 3: an owed channel whose reset answers CHANNEL_PRIVATE is excluded and no longer owed, so the
    /// next launch does not ask for it again.
    func testAnExcludedOwedChannelIsNoLongerOwed() {
        let channel = self.seedChannel(303, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100), invalidatedChannels: [
            AuthorizedAccountState.InvalidatedChannel(peerId: channel, pts: nil, validityMarker: 1)
        ])
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.server.on(Name.getPeerDialogs, .error(code: 400, text: "CHANNEL_PRIVATE"))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.fixture.eventually { self.fixture.accountState()?.invalidatedChannels.isEmpty == true }
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50)
    }

    /// M4's left-open "M2's rest" (the owner, 2026-11-03: "Then do the deferred core items"): an owed channel's record
    /// written again while its reset is in flight (a difference names the channel too long once more: a newer pts, this
    /// launch's marker) outlives the reset's answer, whether that answer excludes the channel or commits; only the
    /// record the reset was sent for goes. Before, every record of the channel went, so a kill before this launch's
    /// next reset lost the newer one.
    private func reAddWhileTheResetIsInFlight(_ channel: PeerId, answer: ScriptedAnswer) {
        self.fixture.seedAccount(state: self.state(pts: 100), invalidatedChannels: [
            AuthorizedAccountState.InvalidatedChannel(peerId: channel, pts: nil, validityMarker: 1)
        ])
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        let _ = self.fixture.transaction { transaction -> Void in
            if let state = transaction.getState() as? AuthorizedAccountState {
                transaction.setState(state.withInvalidatedChannels([AuthorizedAccountState.InvalidatedChannel(peerId: channel, pts: 70, validityMarker: 2)]))
            }
        }
        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: answer))
        self.server.flush()
        // The answer's transaction (a drop, or the reset's commit) and the machine's step after it.
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        self.managerQueueRoundTrip()
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels, [AuthorizedAccountState.InvalidatedChannel(peerId: channel, pts: 70, validityMarker: 2)], "a record written while the reset was in flight was dropped")
    }

    func testARecordWrittenDuringAnExcludingResetIsKept() {
        let channel = self.seedChannel(303, pts: 50, storedMessageId: 10)
        self.reAddWhileTheResetIsInFlight(channel, answer: .error(code: 400, text: "CHANNEL_PRIVATE"))
    }

    func testARecordWrittenDuringACommittingResetIsKept() {
        let channel = self.seedChannel(303, pts: 50, storedMessageId: 10)
        self.reAddWhileTheResetIsInFlight(channel, answer: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(303), topMessage: 10, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 10, channelId: 303, date: self.baseDate)],
            chats: [StateSyncApi.broadcastChannel(id: 303, title: "C303")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
    }

    // MARK: - Task 7: view polls

    private func channelPolls() -> Int {
        return self.server.requestNames.filter { $0 == Name.getChannelDifference }.count
    }

    /// A watched channel is polled after 1 s, then again after each answer's timeout, and every answer reaches the
    /// view tracker (`channelPolls`); the answer is committed by the channel machine, not replayed as a prebuilt
    /// state. The last view's leaving stops the polls.
    func testWatchedChannelIsPolledUntilUnwatched() {
        let channel = self.seedChannel(305, pts: 50, storedMessageId: 10)
        self.launchIdle()
        let post = StateSyncApi.channelPost(id: 11, channelId: 305, date: self.baseDate + 2)
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, timeout: 1, newMessages: [post])))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 51, timeout: 1)) })
        let timeouts = self.fixture.observe(self.stateManager.channelPolls(peerId: channel))

        self.stateManager.channelWatched(channel)
        XCTAssertFalse(self.server.waitForRequest(Name.getChannelDifference, timeout: 0.5), "polled before the first second")
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference, count: 2, timeout: 5.0))
        let _ = timeouts.wait { $0.count >= 2 }
        XCTAssertEqual(timeouts.values.first, 1)
        self.drainOperationQueue()
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)

        self.stateManager.channelUnwatched(channel)
        self.drainOperationQueue()
        let polls = self.channelPolls()
        XCTAssertFalse(self.server.waitForRequest(Name.getChannelDifference, count: polls + 1, timeout: 2.5), "polled after the last view left: \(self.server.requestNames)")
        self.assertNoUnverifiedReplay()
    }

    /// Two views of one channel are one watch each: the channel keeps being polled until both have left.
    func testChannelIsPolledWhileAnyViewWatches() {
        let channel = self.seedChannel(306, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 50, timeout: 1)) })

        self.stateManager.channelWatched(channel)
        self.stateManager.channelWatched(channel)
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference, count: 1, timeout: 3.0))
        self.stateManager.channelUnwatched(channel)
        let polls = self.channelPolls()
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference, count: polls + 1, timeout: 3.0), "the second view's polls stopped")
        self.stateManager.channelUnwatched(channel)
        self.drainOperationQueue()
        let after = self.channelPolls()
        XCTAssertFalse(self.server.waitForRequest(Name.getChannelDifference, count: after + 1, timeout: 2.5), "polled after both views left")
    }

    /// The manager's teardown stops a watched channel's polls: its timer is cancelled with the host.
    func testTeardownStopsViewPolls() {
        let channel = self.seedChannel(307, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 50, timeout: 1)) })

        self.stateManager.channelWatched(channel)
        self.drainOperationQueue()
        self.server.dropUpdateSinks()
        self.stateManager = nil
        self.fixture.releaseStateManager()
        XCTAssertFalse(self.server.waitForRequest(Name.getChannelDifference, timeout: 2.0), "a torn-down manager polled: \(self.server.requestNames)")
    }

    // MARK: - The final review's I1 and I2

    /// A channel excluded by CHANNEL_PRIVATE is the account's again when its chat is opened (`channelOpened`, which
    /// `AccountViewTracker` feeds for a channel's first view): it is polled at once.
    func testOpeningAnExcludedChannelPollsItAgain() {
        let channel = self.seedChannel(311, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .error(code: 400, text: "CHANNEL_PRIVATE"))
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 311, date: self.baseDate + 1),
            StateSyncApi.channelPost(id: 12, channelId: 311, date: self.baseDate + 2)
        ])))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 12, channelId: 311, date: self.baseDate + 2), pts: 52)
        ], date: self.baseDate + 2, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50)

        self.stateManager.channelOpened(channel)
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference, count: 2))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 52)
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
    }

    /// A channel another process left owed while the app runs (the extension's budget ended its reset) is reset at the
    /// app's next poll, once: a later poll does not ask it again.
    func testAnOwedResetFromAnotherProcessIsTakenAtTheNextPoll() {
        let channel = self.seedChannel(312, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.fixture.transaction { transaction -> Void in
            if let state = transaction.getState() as? AuthorizedAccountState {
                transaction.setState(state.withInvalidatedChannels([AuthorizedAccountState.InvalidatedChannel(peerId: channel, pts: nil, validityMarker: 7)]))
            }
        }
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)) })
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(312), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 312, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 312, title: "C312")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))

        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)

        self.fixture.resetStateManager()
        self.drainOperationQueue()
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getPeerDialogs }.count, 1)
    }

    /// A slice that names a channel too long starts the channel's reset as soon as it commits, beside the chain's next
    /// slice, as the old path does (the owner, 2026-11-02: "Start after first slice", superseding M3's chain-end rule):
    /// the reset is asked while the second getDifference is still unanswered, and commits before the chain ends; the
    /// catch-up then ends with the chain.
    func testASliceStartsItsChannelResetBeforeTheChainEnds() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getDifference, .hold)
        self.server.on(Name.getPeerDialogs, .result(self.dialogs(topMessage: 15, pts: 60)))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs), "the reset waited for the chain's end")
        self.fixture.eventually {
            return self.fixture.channelState(channel)?.pts == 60
        }
        XCTAssertEqual(self.isUpdating.values, [true])

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.difference(
            state: StateSyncApi.state(pts: 200, qts: 5, date: self.baseDate + 2, seq: 10)
        ))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getPeerDialogs }.count, 1)
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 200)
        XCTAssertEqual(self.significantUpdates.values.count, 1)
        self.assertNoUnverifiedReplay()
    }

    /// A reset a slice started that is still running when the chain ends: the catch-up goes on until it commits.
    func testTheCatchUpWaitsForASliceResetStillRunningAtTheChainsEnd() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            state: StateSyncApi.state(pts: 200, qts: 5, date: self.baseDate + 2, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.fixture.eventually {
            return self.fixture.accountState()?.state?.pts == 200
        }
        XCTAssertEqual(self.isUpdating.values, [true])

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.dialogs(topMessage: 15, pts: 60))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }

    private func channelPeer(_ id: Int64) -> PeerId {
        return StateSyncFixture.channelPeerId(id)
    }
}
