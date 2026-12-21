import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The launch sync timeline fed by a real launch (`Network.launchTimeline`): the poll, the chat list's updating flips,
/// idle and, on the core path, what started each catch-up. The fixture has no `Account`, so the title's `state` lines and
/// `titleCleared` are not fed here.
final class LaunchSyncTimelineLaunchTests: StateSyncTestCase {
    func testALaunchLogsItsPollTheChatListsUpdatingAndIdle() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        let record = self.network.launchTimeline!.record
        XCTAssertEqual(record.polls.count, 1)
        XCTAssertLessThanOrEqual(record.polls[0].queued, record.polls[0].answered!)
        XCTAssertEqual(record.chatListUpdating, [true, false])
        XCTAssertLessThanOrEqual(record.polls[0].answered!, record.marks[.idle]!)
        let path: String
        switch StateSyncFixture.variant {
        case .old:
            path = "path=old "
        case .core:
            path = "path=core "
        case .oneMachine:
            path = "path=one "
        }
        XCTAssertTrue(record.summaryLine().contains(path))
    }

    func testACoreLaunchLogsItsChainStartAsLaunch() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore)
        self.launchIdle()

        XCTAssertEqual(self.network.launchTimeline!.record.chainStarts, [.launch])
    }

    /// The launch's poll is still out when the session changes and the engine lists it: it answers for the reset, so the
    /// launch logs one poll and one chain.
    func testACoveredLaunchResetLogsOnePollAndNoSecondChain() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.server.pushSessionReset(pending: [Name.getDifference])
        self.server.flush()
        self.managerQueueRoundTrip()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        let record = self.network.launchTimeline!.record
        XCTAssertEqual(record.polls.count, 1)
        XCTAssertEqual(record.chainStarts, [.launch])
        XCTAssertEqual(record.chatListUpdating, [true, false])
    }

    func testASessionResetAfterIdleLogsTheSecondPollAndTheTitleComingBack() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore)
        self.launchIdle()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.server.pushSessionReset()
        self.isUpdating.wait { $0 == [true, false, true, false] }

        let record = self.network.launchTimeline!.record
        XCTAssertEqual(record.chainStarts, [.launch, .sessionReset])
        XCTAssertEqual(record.polls.count, 2)
        XCTAssertEqual(record.chatListUpdating, [true, false, true, false])
    }
}
