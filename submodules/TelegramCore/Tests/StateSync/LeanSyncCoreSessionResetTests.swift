import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A session reset the running poll will answer (launch sync time, Part 2): the engine lists the requests the new
/// session answers with the reset, and on the core path a reset whose list holds the running getDifference starts no
/// second poll. Any other reset polls again; the old path polls after every reset, as before.
final class LeanSyncCoreSessionResetTests: StateSyncTestCase {
    private func differenceCount() -> Int {
        return self.server.requestNames.filter { $0 == Name.getDifference }.count
    }

    /// The launch's poll, held, and the reset pushed and read by the manager while it is.
    private func launchWithHeldPoll() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
    }

    private func pushReset(pending: [String]) {
        self.server.pushSessionReset(pending: pending)
        self.server.flush()
        self.managerQueueRoundTrip()
    }

    func testAResetThePollWillAnswerStartsNoSecondPoll() {
        self.launchWithHeldPoll()
        self.pushReset(pending: [Name.getDifference])
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))

        if StateSyncFixture.useLeanSyncCore {
            self.isUpdating.wait { $0 == [true, false] }
            self.drainOperationQueue()
            XCTAssertEqual(self.differenceCount(), 1, "the poll's answer covers the reset: \(self.server.requestNames)")
            XCTAssertEqual(self.isUpdating.values, [true, false], "the title does not come back")
        } else {
            XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2), "the old path polls after every reset")
            self.isUpdating.wait { $0.last == false }
            self.drainOperationQueue()
            XCTAssertEqual(self.differenceCount(), 2)
        }
    }

    func testAResetNotCarryingThePollStillPolls() {
        self.launchWithHeldPoll()
        self.pushReset(pending: [])
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2), "a reset the poll may not cover polls again")
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        XCTAssertEqual(self.differenceCount(), 2)
    }

    /// The engine had the poll's answer before the notice, so it no longer lists the poll; the manager may read the reset
    /// before the answer.
    func testAResetAfterTheEngineHadThePollsAnswerStillPolls() {
        self.launchWithHeldPoll()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        self.server.pushSessionReset(pending: [Name.getDifference])

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2), "the reset names nothing pending: it polls again")
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        XCTAssertEqual(self.differenceCount(), 2)
    }

    /// A reset that lists a poll the chain already finished (its first slice) while the next slice's request is out:
    /// the host judges by the running poll alone.
    func testAResetBetweenSlicesStillPolls() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        let firstSlice = self.server.requests.first(where: { $0.name == Name.getDifference })!.metadata.requestId

        self.server.pushSessionReset(valid: NetworkSessionResetValidRequests(ids: Set([firstSlice])))
        self.server.flush()
        self.managerQueueRoundTrip()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 30, seq: 10)))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 20, seq: 10))))

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 3), "the running slice was not listed: it polls again")
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        XCTAssertEqual(self.differenceCount(), 3)
    }
}
