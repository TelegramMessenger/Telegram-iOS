import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding Part 4: the diagnostics step before `auth.logOut` (`simBindLogOut`, which the cleanup of a logged-out
/// account runs in the main app). No state context: the cleanup's account has none.
final class SimBindDiagnosticsLogoutTests: SimBindContextTestCase {
    private static let D = SimBindContextTestCase.reportDiagnostics
    private static let L = "auth.logOut"

    private var realNow: Int32 {
        return Int32(Date().timeIntervalSince1970)
    }

    private func diagnosticsOn() {
        self.setSwitches(enabled: false, diagnostics: true)
    }

    private func queueEvent() {
        let now = self.realNow
        let _ = self.fixture.wait(updateSimBindDiagnosticsQueue(postbox: self.fixture.postbox, { queue in
            var queue = queue
            queue.events = [SimDiagnosticEvent(eventId: "00000000000000a1", trigger: .resume, network: .wifi, clientDate: now)]
            return queue
        }))
    }

    private func loggedOut() -> ScriptedAnswer {
        return .result(Api.auth.LoggedOut.loggedOut(.init(flags: 0, futureAuthToken: nil)))
    }

    private func emptyUpdates() -> Api.Updates {
        return StateSyncApi.updates([], date: self.baseDate, seq: 0)
    }

    /// Starts the logout and returns a flag set once it completes.
    private func startLogOut(runsSimBindDiagnostics: Bool = true, diagnosticsTimeout: Double = 5.0) -> Atomic<Bool> {
        let completed = Atomic<Bool>(value: false)
        self.disposables.append(simBindLogOut(postbox: self.fixture.postbox, network: self.network, runsSimBindDiagnostics: runsSimBindDiagnostics, diagnosticsTimeout: diagnosticsTimeout, networkType: .single(.wifi)).start(completed: {
            let _ = completed.swap(true)
        }))
        return completed
    }

    private func finishLogOut(_ completed: Atomic<Bool>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(self.server.waitForRequest(Self.L), "auth.logOut did not go", file: file, line: line)
        XCTAssertTrue(self.server.release(Self.L, with: self.loggedOut()), file: file, line: line)
        self.fixture.eventually(file: file, line: line) {
            return completed.with { $0 }
        }
    }

    func testALogoutEventThenLogOut() {
        self.diagnosticsOn()
        self.queueEvent()
        let completed = self.startLogOut()

        XCTAssertTrue(self.server.waitForRequest(Self.D), "the logout event was not sent")
        let events = self.sentDiagnostics(0)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.last?.trigger, "logout")
        XCTAssertEqual(self.count(Self.L), 0, "auth.logOut went before the diagnostics call ended")
        XCTAssertTrue(self.server.release(Self.D, with: .result(self.emptyUpdates())))
        self.finishLogOut(completed)
    }

    func testASilentNetworkStillLogsOut() {
        self.diagnosticsOn()
        let completed = self.startLogOut(diagnosticsTimeout: 0.5)
        XCTAssertTrue(self.server.waitForRequest(Self.D))
        XCTAssertTrue(self.server.waitForRequest(Self.L, timeout: 1.5), "a silent network kept auth.logOut back past the timeout")
        XCTAssertTrue(self.server.release(Self.L, with: self.loggedOut()))
        self.fixture.eventually {
            return completed.with { $0 }
        }
    }

    func testAnErrorStillLogsOut() {
        self.diagnosticsOn()
        let completed = self.startLogOut()
        XCTAssertTrue(self.server.waitForRequest(Self.D))
        XCTAssertTrue(self.server.release(Self.D, with: .error(code: 500, text: "INTERNAL")))
        self.finishLogOut(completed)
    }

    func testTheSwitchOffOrUnknownSendsOnlyLogOut() {
        let off = self.startLogOut()
        self.finishLogOut(off)
        XCTAssertEqual(self.count(Self.D), 0)

        self.clearAppConfiguration()
        let unknown = self.startLogOut()
        XCTAssertTrue(self.server.waitForRequest(Self.L, count: 2))
        XCTAssertTrue(self.server.release(Self.L, with: self.loggedOut()))
        self.fixture.eventually {
            return unknown.with { $0 }
        }
        XCTAssertEqual(self.count(Self.D), 0)
        XCTAssertEqual(self.diagnosticsQueue().events, [])
    }

    func testWithoutTheMainAppGateOnlyLogOut() {
        self.diagnosticsOn()
        let completed = self.startLogOut(runsSimBindDiagnostics: false)
        self.finishLogOut(completed)
        XCTAssertEqual(self.count(Self.D), 0)
        XCTAssertEqual(self.diagnosticsQueue().events, [])
    }

    func testNoSendDuringAFloodWait() {
        self.diagnosticsOn()
        let floodUntil = self.realNow + 600
        let _ = self.fixture.wait(updateSimBindDiagnosticsQueue(postbox: self.fixture.postbox, { queue in
            var queue = queue
            queue.floodUntil = floodUntil
            return queue
        }))
        let completed = self.startLogOut()
        self.finishLogOut(completed)
        XCTAssertEqual(self.count(Self.D), 0)
        XCTAssertEqual(self.diagnosticsQueue().events.map(\.trigger), [.logout])
    }

    func testTheDefaultTimeoutIs5Seconds() {
        self.diagnosticsOn()
        let started = CFAbsoluteTimeGetCurrent()
        let completed = Atomic<Double?>(value: nil)
        self.disposables.append(simBindDiagnosticsBeforeLogout(postbox: self.fixture.postbox, network: self.network, networkType: .single(.wifi)).start(completed: {
            let _ = completed.swap(CFAbsoluteTimeGetCurrent() - started)
        }))
        XCTAssertTrue(self.server.waitForRequest(Self.D))
        self.fixture.eventually(timeout: 8.0) {
            return completed.with { $0 } != nil
        }
        let elapsed = completed.with { $0 } ?? 0.0
        XCTAssertGreaterThan(elapsed, 4.5)
        XCTAssertLessThanOrEqual(elapsed, 6.0)
    }
}
