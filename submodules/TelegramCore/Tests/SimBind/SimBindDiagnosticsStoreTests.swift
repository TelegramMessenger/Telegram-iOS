import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding Part 4: the diagnostics queue in the account's preferences, the cohort switch, the sign-in marker and
/// the wire form of an event.
final class SimBindDiagnosticsStoreTests: SimBindContextTestCase {
    private func fullEvent() -> SimDiagnosticEvent {
        return SimDiagnosticEvent(
            eventId: "00000000000000a1",
            correlationId: "00000000000000b2",
            trigger: .resume,
            network: .cellular,
            clientDate: 1_800_000_000,
            backgroundSeconds: 300,
            checkDurationMs: 120,
            reason: .boundMissing,
            uiEvent: .clearedTap,
            cachedStateAgeSeconds: 40,
            lastServerOutcome: "error:SIM_BIND_UNAVAILABLE"
        )
    }

    func testTheQueueRoundTrips() {
        let episode = SimDiagnosticEpisode(id: "00000000000000c3", kind: .restricted)
        let written = self.fixture.wait(updateSimBindDiagnosticsQueue(postbox: self.fixture.postbox, { queue in
            var queue = queue
            queue.events = [self.fullEvent(), SimDiagnosticEvent(eventId: "00000000000000a2", trigger: .logout, network: .wifi, clientDate: 1_800_000_001)]
            queue.episode = episode
            queue.floodUntil = 1_800_000_100
            return queue
        }))
        XCTAssertEqual(written?.events.count, 2)
        let read = self.diagnosticsQueue()
        XCTAssertEqual(read, written)
        XCTAssertEqual(read.episode, episode)
    }

    func testTheSwitchIsUnknownWithoutAConfiguration() {
        self.clearAppConfiguration()
        XCTAssertEqual(self.fixture.wait(simBindDiagnosticsSwitch(postbox: self.fixture.postbox) |> take(1)), .some(nil))
        self.setSwitches(enabled: true)
        XCTAssertEqual(self.fixture.wait(simBindDiagnosticsSwitch(postbox: self.fixture.postbox) |> take(1)), .some(false))
        self.setSwitches(enabled: false, diagnostics: true)
        XCTAssertEqual(self.fixture.wait(simBindDiagnosticsSwitch(postbox: self.fixture.postbox) |> take(1)), .some(true))
    }

    func testASignInSetsTheLoginMarker() {
        XCTAssertFalse(self.diagnosticsQueue().pendingLogin)
        let _ = self.fixture.transaction { transaction in
            initializedAppSettingsAfterLogin(transaction: transaction, appVersion: "1.0", syncContacts: false)
        }
        XCTAssertTrue(self.diagnosticsQueue().pendingLogin)
    }

    func testTheWireFormCarriesOnlyIOSFields() {
        let allowedBits: [Int32] = [0, 1, 2, 3, 4, 5, 9, 10, 14]
        let expectedFlags = allowedBits.reduce(Int32(0)) { $0 | (1 << $1) }

        switch makeInputSimBindDiagnosticEvent(self.fullEvent()) {
        case let .inputSimBindDiagnosticEvent(data):
            XCTAssertEqual(data.flags, expectedFlags)
            XCTAssertEqual(data.eventId, "00000000000000a1")
            XCTAssertEqual(data.correlationId, "00000000000000b2")
            XCTAssertEqual(data.trigger, "resume")
            XCTAssertEqual(data.network, "cellular")
            XCTAssertEqual(data.clientDate, 1_800_000_000)
            XCTAssertEqual(data.subscriptions?.count, 0)
            XCTAssertEqual(data.activeSubscriptionCount, 0)
            XCTAssertEqual(data.backgroundSeconds, 300)
            XCTAssertEqual(data.checkDurationMs, 120)
            XCTAssertEqual(data.reason, "bound_missing")
            XCTAssertEqual(data.uiEvent, "cleared_tap")
            XCTAssertEqual(data.cachedStateAgeSeconds, 40)
            XCTAssertEqual(data.lastServerOutcome, "error:SIM_BIND_UNAVAILABLE")
            XCTAssertNil(data.localBoundSubscriptionId)
            XCTAssertNil(data.codeEntry)
            XCTAssertNil(data.retrieverResult)
            XCTAssertNil(data.retrieverError)
            XCTAssertNil(data.sim)
        }

        switch makeInputSimBindDiagnosticEvent(SimDiagnosticEvent(eventId: "00000000000000a2", trigger: .logout, network: .offline, clientDate: 1)) {
        case let .inputSimBindDiagnosticEvent(data):
            XCTAssertEqual(data.flags, (1 << 0) | (1 << 1))
            XCTAssertEqual(data.subscriptions?.count, 0)
            XCTAssertEqual(data.activeSubscriptionCount, 0)
            XCTAssertNil(data.correlationId)
            XCTAssertNil(data.reason)
            XCTAssertEqual(data.network, "offline")
        }
    }
}
