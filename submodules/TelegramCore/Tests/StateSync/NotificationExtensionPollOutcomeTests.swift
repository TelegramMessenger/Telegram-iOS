import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Two outcomes of the notification extension's poll (`standalonePollDifference`) that no other test reaches, pinned
/// before stage 4 moved the poll into `fetchAndApplyDifference(policy: .notificationExtension)`. Flow 12 and Q3 are in
/// `NotificationExtensionPollCharacterizationTests`.
final class NotificationExtensionPollOutcomeTests: StateSyncTestCase {
    override var fixtureProfile: StateSyncFixture.OpenProfile {
        return .notificationExtension
    }

    /// AUTH_KEY_DUPLICATED ends the extension's poll as done (true) after one request: it is not retried, and the
    /// stored state is untouched.
    func testAuthKeyDuplicatedReportsDoneAndWritesNothing() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .error(code: 406, text: "AUTH_KEY_DUPLICATED"))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true])
    }

    /// A stored account state without an inner state (between login and the first updates.getState) ends the
    /// extension's poll as done (true) without a request: the extension does not bootstrap the state, the app's poll
    /// does.
    func testNoInnerStateReportsDoneWithoutARequest() {
        self.fixture.seedAccount(state: nil)
        self.makeStateManager()

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [])
        XCTAssertNotNil(self.fixture.accountState())
        XCTAssertNil(self.fixture.accountState()?.state)
        XCTAssertEqual(self.isUpdating.values, [true])
    }

    /// Old seed 1 of the iterate gate (2026-11-04: `readNotApplied channel302 [7, 9]`; owner: "Targeted tests first
    /// (Recommended)"): the extension's poll resets a too-long channel inline (`getPeerDialogs`), whose dialog carries a
    /// newer inbox mark than the store; the app commits meanwhile, moving the account state, so the extension's replay
    /// is refused, and its poll ends. The app's poll then runs (owner, 2026-11-04: "Run the app's poll too
    /// (Recommended)"), from the new state, where the difference no longer names the channel: the channel's newer mark
    /// must reach the store.
    func testAChannelResetInARefusedExtensionReplayStillReachesTheStore() {
        let channel = self.seedChannel(306, pts: 50, storedMessageId: nil)
        for id in Int32(1) ... 9 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate - 100 + id, authorId: nil, text: "post \(id)")
        }
        self.fixture.seedReadState(peerId: channel, maxIncomingReadId: 7, maxOutgoingReadId: 0, maxKnownId: 9, count: 2)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        let dialogs = StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(306), topMessage: 9, readInboxMaxId: 9, unreadCount: 0, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 9, channelId: 306, date: self.baseDate - 91)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        )
        let fixture = self.fixture!
        let movedState = self.state(pts: 101, qts: 5, seq: 10)
        let committed = Atomic<Bool>(value: false)
        self.server.always(Name.getPeerDialogs, { _ in
            // The app's commit lands while the extension's reset is in flight (an outbox answer's pts, #113 of the seed).
            if !committed.swap(true) {
                fixture.seedAccount(state: movedState)
            }
            return .result(dialogs)
        })
        // From the moved state the server has nothing more to tell.
        self.server.always(Name.getDifference, { _ in
            return .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))
        })

        let _ = self.fixture.wait(self.stateManager.standalonePollDifference(), timeout: 15.0)
        // The app's poll.
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        let inbox = self.fixture.transaction { transaction -> Int32? in
            if case let .idBased(maxIncomingReadId, _, _, _, _)? = transaction.getPeerReadStates(channel)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1 {
                return maxIncomingReadId
            }
            return nil
        } ?? nil
        XCTAssertEqual(inbox, 9, "the channel's newer inbox mark was lost with the refused replay: requests \(self.server.requestNames)")
    }

    /// The extension's budget gap (M7 ledger, 2026-11-04, left open then; the owner, 2026-11-06: "Let's resolve The
    /// extension's budget gap"): the extension's poll resets a too-long channel and its budget ends while the reset's
    /// `getPeerDialogs` is in flight, so its replay never runs. Another writer then moves the account state past the
    /// update (the app's commit), and from there the difference no longer names the channel: the app's next poll must
    /// still reset it, so the channel's newer inbox mark reaches the store.
    func testAChannelResetCutOffByTheExtensionsBudgetStillReachesTheStore() {
        let channel = self.seedChannel(306, pts: 50, storedMessageId: nil)
        for id in Int32(1) ... 9 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate - 100 + id, authorId: nil, text: "post \(id)")
        }
        self.fixture.seedReadState(peerId: channel, maxIncomingReadId: 7, maxOutgoingReadId: 0, maxKnownId: 9, count: 2)
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)

        let poll = self.stateManager.standalonePollDifference().start()
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        // The budget ends (`NotificationService`'s timeout disposes the poll).
        poll.dispose()
        let deadline = Date().addingTimeInterval(5.0)
        while self.server.cancelled.isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertFalse(self.server.cancelled.isEmpty, "the held reset was not cancelled")

        // Another writer moves the account state past the update (only the inner state: an app commit).
        let movedState = self.state(pts: 101, qts: 5, seq: 10)
        self.fixture.transaction { transaction -> Void in
            if let current = transaction.getState() as? AuthorizedAccountState {
                transaction.setState(current.changedState(movedState))
            }
        }
        let baseDate = self.baseDate
        self.server.always(Name.getPeerDialogs, { _ in
            return .result(StateSyncApi.peerDialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(306), topMessage: 9, readInboxMaxId: 9, unreadCount: 0, pts: 60)],
                messages: [StateSyncApi.channelPost(id: 9, channelId: 306, date: baseDate - 91)],
                chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
                state: StateSyncApi.state(pts: 101, qts: 5, date: baseDate + 1, seq: 10)
            ))
        })
        // From the moved state the server has nothing more to tell.
        self.server.always(Name.getDifference, { _ in
            return .result(StateSyncApi.differenceEmpty(date: baseDate + 2, seq: 10))
        })

        // The app's poll.
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        let inbox = self.fixture.transaction { transaction -> Int32? in
            if case let .idBased(maxIncomingReadId, _, _, _, _)? = transaction.getPeerReadStates(channel)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1 {
                return maxIncomingReadId
            }
            return nil
        } ?? nil
        XCTAssertEqual(inbox, 9, "the channel's newer inbox mark was lost with the extension's cut-off reset: requests \(self.server.requestNames)")
    }
}
