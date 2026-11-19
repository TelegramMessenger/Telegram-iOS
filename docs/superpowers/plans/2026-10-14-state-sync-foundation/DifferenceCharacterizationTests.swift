import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// getDifference cycles of the main app (`pollDifference`), pinned as they behave at 171825ce49.
final class DifferenceCharacterizationTests: StateSyncTestCase {
    /// Flow 1a. An empty difference stores its date and seq and keeps pts and qts. Nothing is dispatched.
    func testLaunchWithEmptyDifference() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 60, seq: 11)))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.significantUpdates.wait { $0.count == 1 }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 60, seq: 11))
        XCTAssertEqual(self.notifiedMessageIds(), [])
    }

    /// Flow 1b. A difference with one incoming message stores it, advances the state and notifies once.
    func testLaunchWithMessageStoresAndNotifies() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(101, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 30, seq: 10)
        )))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.waitForNotification(of: self.messageId(user, 101))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 101, qts: 5, date: self.baseDate + 30, seq: 10))
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101)]])
    }

    /// Flow 1c. A differenceSlice is continued from its intermediate state (already stored when the second
    /// request is built); events of both slices are delivered once, after the final difference.
    func testSliceChainContinuesFromIntermediateState() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            newMessages: [self.incomingMessage(101, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(102, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 200, qts: 5, date: self.baseDate + 20, seq: 10)
        )))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.waitForNotification(of: self.messageId(user, 102))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 150, date: self.baseDate + 10, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 200, qts: 5, date: self.baseDate + 20, seq: 10))
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101), self.messageId(user, 102)]])
    }

    /// Flow 2. With no inner state the first poll bootstraps through updates.getState, stores it and polls
    /// again at once (no backoff).
    func testNoInnerStateBootstrapsWithGetState() {
        self.fixture.seedAccount(state: nil)
        self.makeStateManager()
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 300, qts: 7, date: self.baseDate, seq: 20)))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getState, Name.getDifference])
        self.assertGetDifference(1, pts: 300, date: self.baseDate, qts: 7)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 300, qts: 7, date: self.baseDate + 5, seq: 20))
    }

    /// Flow 3, pins Q1. differenceTooLong resets the account (getState, then the first dialogs page and
    /// the pinned dialogs) and adopts getState's state, ignoring the pts the difference carried. The poll
    /// cycle never ends: isUpdating stays true and significantStateUpdateCompleted never fires.
    func testDifferenceTooLongResetsAccountAndStaysUpdating() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30))))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the reset removed it.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(Array(names.prefix(2)), [Name.getDifference, Name.getState])
        XCTAssertEqual(Set(names.dropFirst(2)), [Name.getDialogs, Name.getPinnedDialogs])
        XCTAssertEqual(names.count, 4)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30))
        // Q1: the cycle is never finished.
        XCTAssertEqual(self.isUpdating.values, [true])
        XCTAssertTrue(self.significantUpdates.values.isEmpty)
    }

    /// Flow 14, the ordering contract (spec section 3): a differenceSlice continuation runs BEFORE update
    /// groups pushed while the poll was in flight, so the push is applied against the final state. If the
    /// continuation were queued behind the push (a real dispatch instead of the inline Queue.async), the
    /// push would be checked against the slice's pts, found to be a hole, and a third getDifference would
    /// follow the gap wait.
    func testSliceContinuationRunsBeforeGroupsPushedMidPoll() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        self.server.push(StateSyncApi.updateShortMessage(id: 201, userId: 200, pts: 201, date: self.baseDate + 30))
        self.server.flush()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(state: StateSyncApi.state(pts: 200, qts: 5, date: self.baseDate + 20, seq: 10))))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceSlice(
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        ))))

        self.waitForNotification(of: self.messageId(user, 201))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 150, date: self.baseDate + 10, qts: 5)
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 201)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 201)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Flow 15, pins Q8. An RPC result handed to the manager before reset() is dropped: the update service
    /// that would parse it is created by reset().
    func testAddUpdatesBeforeResetIsDropped() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.fixture.addUpdates(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 101, date: self.baseDate + 5))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5)
        XCTAssertNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 100)
    }
}

/// The notification extension's poll (`standalonePollDifference`), over a Postbox opened with the
/// extension's flags. The extension never calls reset(): no update sink, no operation queue.
final class NotificationExtensionPollCharacterizationTests: StateSyncTestCase {
    override var fixtureProfile: StateSyncFixture.OpenProfile {
        return .notificationExtension
    }

    /// Flow 12. Each call fetches one difference with `date: Int32.max` and replays it keeping the stored
    /// date; it returns false after a slice and true after the final difference. Events are dropped and
    /// isUpdating is never touched.
    func testStandalonePollSendsMaxDateAndKeepsStoredDate() {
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

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), false)
        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5)
        self.assertGetDifference(1, pts: 150, date: Int32.max, qts: 6)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 200, qts: 7, date: self.baseDate, seq: 12))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 102)))
        XCTAssertEqual(self.notifiedMessageIds(), [])
        XCTAssertEqual(self.isUpdating.values, [true])
    }
}
