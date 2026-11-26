import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The launch lead (launch sync time, Part 3): a network created to await one tells its main session so, and marks the
/// account's first sync request of the process (`request(…, asLaunchLead: true)`, the network's `launchLeadAvailable`): the launch's getDifference on both paths,
/// a first launch's batch on the core path (folders included), the old path's getState with no inner state. Nothing
/// later, nothing on a network that does not await one.
final class LaunchLeadMarkingTests: StateSyncTestCase {
    private func awaitingNetwork() {
        self.network = Network.makeForTesting(engine: self.server, basePath: self.fixture.basePath + "/network-lead", encryptionProvider: UnusedEncryptionProvider(), awaitsLaunchLead: true)
        self.network.shouldKeepConnection.set(.single(true))
    }

    private func leads() -> [String] {
        return self.server.requests.filter(\.isLaunchLead).map(\.name)
    }

    func testTheLaunchPollIsTheLead() {
        self.awaitingNetwork()
        XCTAssertEqual(self.server.awaitedLaunchLead, 1, "the main session awaits a lead")
        self.launchIdle()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.server.pushSessionReset()
        self.isUpdating.wait { $0.count >= 4 && $0.last == false }
        self.drainOperationQueue()

        let polls = self.server.requests.filter { $0.name == Name.getDifference }
        XCTAssertGreaterThanOrEqual(polls.count, 2)
        XCTAssertEqual(polls.map(\.isLaunchLead), [true] + Array(repeating: false, count: polls.count - 1))
        XCTAssertEqual(self.leads(), [Name.getDifference], "nothing else is marked")
    }

    func testAFirstLaunchMarksTheWholeBatch() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore)
        self.awaitingNetwork()
        self.fixture.seedAccount(state: nil)
        self.makeStateManager()
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 300, qts: 7, date: self.baseDate, seq: 20)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDialogFilters, .result(StateSyncApi.dialogFilters()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.leads(), [Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters])
    }

    func testAFreshLoginOnTheOldPathMarksGetState() throws {
        try XCTSkipIf(StateSyncFixture.useLeanSyncCore)
        self.awaitingNetwork()
        self.fixture.seedAccount(state: nil)
        self.makeStateManager()
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 300, qts: 7, date: self.baseDate, seq: 20)))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.leads(), [Name.getState])
    }

    func testANetworkNotAwaitingMarksNothing() {
        self.launchIdle()

        XCTAssertEqual(self.server.awaitedLaunchLead, 0)
        XCTAssertEqual(self.leads(), [])
    }
}
