import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding Part 4: what the context records from states, prompts and the sign-in marker, and how the queue is sent
/// (`SimBindDiagnostics`). The check and flow events are `SimBindDiagnosticsCheckTests`.
///
/// The scripted server keeps every update sink, so a "relaunch" here is a second context beside the first: the first
/// gets no new triggers.
final class SimBindDiagnosticsTests: SimBindContextTestCase {
    private static let D = SimBindContextTestCase.reportDiagnostics
    private static let restricted: Int32 = SimBindContextTestCase.requiredBit | SimBindContextTestCase.restrictedBit
    private static let free: Int32 = SimBindContextTestCase.requiredBit

    private func diagnosticsOn() {
        self.setSwitches(enabled: true, diagnostics: true)
    }

    private func setLoginMarker() {
        let _ = self.fixture.wait(updateSimBindDiagnosticsQueue(postbox: self.fixture.postbox, { queue in
            var queue = queue
            queue.pendingLogin = true
            return queue
        }))
    }

    private func waitForState(_ predicate: @escaping (SimBindState) -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        guard let context = self.context else {
            XCTFail("no context", file: file, line: line)
            return
        }
        let state = self.fixture.wait(context.state |> filter { state in
            return state.flatMap(predicate) ?? false
        } |> take(1), file: file, line: line)
        XCTAssertNotNil(state ?? nil, file: file, line: line)
    }

    private func pushRestrictedAndWaitForSend(file: StaticString = #filePath, line: UInt = #line) {
        self.server.push(self.stateUpdates(flags: Self.restricted))
        XCTAssertTrue(self.server.waitForRequest(Self.D), "the restriction was not sent", file: file, line: line)
    }

    func testNothingIsRecordedOrSentWithTheSwitchOff() {
        self.makeContext()
        self.server.push(self.stateUpdates(flags: Self.restricted))
        self.fixture.eventually {
            return self.diagnosticsQueue().episode != nil
        }
        self.assertNone(Self.D, "a diagnostics call went with the switch off")
        XCTAssertEqual(self.diagnosticsQueue().events, [])
    }

    func testNothingIsRecordedOrSentWhileTheSwitchIsUnknown() {
        self.clearAppConfiguration()
        self.makeContext()
        self.server.push(self.stateUpdates(flags: Self.restricted))
        self.fixture.eventually {
            return self.savedState()?.restricted == true
        }
        self.assertNone(Self.D, "a diagnostics call went while the switch was unknown")
        XCTAssertEqual(self.diagnosticsQueue().events, [])
    }

    /// Right after a sign-in the store has no app configuration until `help.getAppConfig` answers: a freeze seen
    /// meanwhile is recorded once the switch is known.
    func testAFreezeSeenWhileTheSwitchIsUnknownIsRecordedOnceItIsOn() {
        self.clearAppConfiguration()
        self.makeContext()
        self.server.push(self.stateUpdates(flags: Self.restricted))
        self.fixture.eventually {
            return self.savedState()?.restricted == true
        }
        self.assertNone(Self.D, "a diagnostics call went while the switch was unknown")
        XCTAssertEqual(self.diagnosticsQueue().events, [])

        self.diagnosticsOn()
        XCTAssertTrue(self.server.waitForRequest(Self.D), "the freeze seen while the switch was unknown was not sent")
        XCTAssertEqual(self.sentDiagnostics(0).map(\.uiEvent), ["verify_shown"])
    }

    func testARestrictedPushIsRecordedAndSent() {
        self.diagnosticsOn()
        self.makeContext()
        self.pushRestrictedAndWaitForSend()

        let events = self.sentDiagnostics(0)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.uiEvent, "verify_shown")
        XCTAssertEqual(events.first?.trigger, "recovery")
        XCTAssertEqual(events.first?.network, "wifi")
        XCTAssertEqual((events.first?.flags ?? 0) & 3, 3)
        XCTAssertNotNil(events.first?.correlationId)

        XCTAssertTrue(self.server.release(Self.D, with: .result(self.stateUpdates(flags: Self.restricted))))
        self.fixture.eventually {
            return self.diagnosticsQueue().events.isEmpty
        }
    }

    func testTheAnswersStateReachesTheContext() {
        self.diagnosticsOn()
        self.makeContext()
        self.pushRestrictedAndWaitForSend()
        let first = self.sentDiagnostics(0).first

        XCTAssertTrue(self.server.release(Self.D, with: .result(self.stateUpdates(flags: Self.free))))
        self.waitForState { !$0.restricted }

        XCTAssertTrue(self.server.waitForRequest(Self.D, count: 2), "the episode's end was not sent")
        let second = self.sentDiagnostics(1)
        XCTAssertEqual(second.map(\.uiEvent), ["cleared_auto"])
        XCTAssertEqual(second.first?.correlationId, first?.correlationId)
    }

    func testIdsStayTheSameOnRetry() {
        self.diagnosticsOn()
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.makeContext(foreground: foreground.get())
        self.pushRestrictedAndWaitForSend()
        XCTAssertTrue(self.server.release(Self.D, with: .error(code: 500, text: "INTERNAL")))

        foreground.set(false)
        foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(Self.D, count: 2), "the foreground did not send the kept event again")
        XCTAssertEqual(self.sentDiagnostics(1).map(\.eventId), self.sentDiagnostics(0).map(\.eventId))
    }

    func testEventsAddedDuringASendStay() {
        self.diagnosticsOn()
        self.makeContext()
        self.pushRestrictedAndWaitForSend()

        // While the first call waits, the episode ends: its event is added after the batch was taken.
        self.server.push(self.stateUpdates(flags: Self.free))
        self.fixture.eventually {
            return self.diagnosticsQueue().events.count == 2
        }
        XCTAssertTrue(self.server.release(Self.D, with: .result(self.stateUpdates(flags: Self.free))))

        XCTAssertTrue(self.server.waitForRequest(Self.D, count: 2), "the event added during the send was not sent")
        XCTAssertEqual(self.sentDiagnostics(1).map(\.uiEvent), ["cleared_auto"])
    }

    func testAFloodWaitHoldsSendingUntilItEnds() {
        self.diagnosticsOn()
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.makeContext(foreground: foreground.get())
        self.pushRestrictedAndWaitForSend()
        XCTAssertTrue(self.server.release(Self.D, with: .error(code: 420, text: "FLOOD_WAIT_2")))
        self.fixture.eventually {
            return self.diagnosticsQueue().floodUntil != nil
        }

        self.server.push(self.stateUpdates(flags: Self.free))
        self.fixture.eventually {
            return self.diagnosticsQueue().events.count == 2
        }
        foreground.set(false)
        foreground.set(true)
        self.assertNone(Self.D, beyond: 1, "a diagnostics call went during the flood wait")

        self.advance(3)
        XCTAssertTrue(self.server.waitForRequest(Self.D, count: 2, timeout: 4.0), "the flood wait's end did not send")
    }

    func testAFloodWaitSurvivesARestart() {
        self.diagnosticsOn()
        self.makeContext()
        self.pushRestrictedAndWaitForSend()
        XCTAssertTrue(self.server.release(Self.D, with: .error(code: 420, text: "FLOOD_WAIT_60")))
        self.fixture.eventually {
            return self.diagnosticsQueue().floodUntil != nil
        }

        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.makeContext(foreground: foreground.get())
        self.assertNone(Self.D, beyond: 1, "a relaunch sent during the flood wait")

        self.advance(61)
        foreground.set(false)
        foreground.set(true)
        XCTAssertTrue(self.server.waitForRequest(Self.D, count: 2), "the foreground after the flood wait did not send")
    }

    func testADiagnosticsFloodLeavesReportsAlone() {
        self.diagnosticsOn()
        self.saveState(flags: Self.mainDevice)
        self.setLoginMarker()
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.makeContext(foreground: foreground.get())

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        XCTAssertTrue(self.server.waitForRequest(Self.D), "the login was not sent")
        XCTAssertTrue(self.server.release(Self.D, with: .error(code: 420, text: "FLOOD_WAIT_600")))
        self.fixture.eventually {
            return self.lineage()?.lastRoutineReportAt != nil && self.diagnosticsQueue().floodUntil != nil
        }

        foreground.set(false)
        self.advance(3_700)
        foreground.set(true)
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus, count: 2), "a diagnostics flood wait stopped a report")
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
    }

    func testAnInvalidBatchIsDropped() {
        self.diagnosticsOn()
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.makeContext(foreground: foreground.get())
        self.pushRestrictedAndWaitForSend()
        XCTAssertTrue(self.server.release(Self.D, with: .error(code: 400, text: "SIM_BIND_DIAGNOSTICS_INVALID")))
        self.fixture.eventually {
            return self.diagnosticsQueue().events.isEmpty
        }

        foreground.set(false)
        foreground.set(true)
        self.assertNone(Self.D, beyond: 1, "a dropped batch was sent again")
    }

    func testTheEpisodeSurvivesARestart() {
        self.diagnosticsOn()
        self.makeContext()
        self.pushRestrictedAndWaitForSend()
        XCTAssertTrue(self.server.release(Self.D, with: .result(self.stateUpdates(flags: Self.restricted))))
        self.fixture.eventually {
            return self.diagnosticsQueue().events.isEmpty && self.savedState()?.restricted == true
        }

        self.makeContext()
        self.assertNone(Self.D, beyond: 1, "a relaunch under the same restriction recorded it again")
        XCTAssertEqual(self.diagnosticsQueue().events, [])
        XCTAssertEqual(self.diagnosticsQueue().episode?.kind, .restricted)
    }

    func testAPromptStateAloneRecordsNothing() {
        self.diagnosticsOn()
        self.makeContext()
        self.server.push(self.stateUpdates(flags: Self.free, prompt: .simBindPromptBind))
        self.waitForState { $0.prompt != nil }

        self.assertNone(Self.D, "a prompt nobody saw was recorded")
        XCTAssertEqual(self.diagnosticsQueue().events, [])
        XCTAssertNil(self.diagnosticsQueue().episode)
    }

    func testAPromptShownRecordsOnce() {
        self.diagnosticsOn()
        self.makeContext()
        self.server.push(self.stateUpdates(flags: Self.free, prompt: .simBindPromptBind))
        self.waitForState { $0.prompt != nil }

        self.context?.promptShown()
        self.context?.promptShown()

        XCTAssertTrue(self.server.waitForRequest(Self.D), "the shown prompt was not sent")
        self.assertNone(Self.D, beyond: 1, "the prompt was recorded twice")
        let events = self.sentDiagnostics(0)
        XCTAssertEqual(events.map(\.uiEvent), ["verify_shown"])
        XCTAssertEqual(events.first?.trigger, "bind")
        XCTAssertEqual(self.diagnosticsQueue().events.count, 1)
    }

    func testAPromptShownInTheBackgroundWaitsForTheForeground() {
        let foreground = ValuePromise<Bool?>(false, ignoreRepeated: true)
        self.diagnosticsOn()
        self.makeContext(diagnosticsForeground: foreground.get())
        self.server.push(self.stateUpdates(flags: Self.free, prompt: .simBindPromptBind))
        self.waitForState { $0.prompt != nil }

        self.context?.promptShown()
        self.assertNone(Self.D, "a prompt shown while the app was in the background was recorded")
        XCTAssertEqual(self.diagnosticsQueue().events, [])

        foreground.set(true)
        XCTAssertTrue(self.server.waitForRequest(Self.D), "the prompt was not recorded once the app was active")
        XCTAssertEqual(self.sentDiagnostics(0).map(\.uiEvent), ["verify_shown"])
    }

    func testAPromptGoneBeforeTheForegroundIsNeverRecorded() {
        let foreground = ValuePromise<Bool?>(false, ignoreRepeated: true)
        self.diagnosticsOn()
        self.makeContext(diagnosticsForeground: foreground.get())
        self.server.push(self.stateUpdates(flags: Self.free, prompt: .simBindPromptBind))
        self.waitForState { $0.prompt != nil }
        self.context?.promptShown()
        self.server.push(self.stateUpdates(flags: Self.free))
        self.waitForState { $0.prompt == nil }

        foreground.set(true)
        self.assertNone(Self.D, "a prompt nobody saw was recorded")
        XCTAssertEqual(self.diagnosticsQueue().events, [])
    }

    func testALoginMarkerBecomesALoginEvent() {
        self.diagnosticsOn()
        self.setLoginMarker()
        self.makeContext()

        XCTAssertTrue(self.server.waitForRequest(Self.D), "the login was not sent")
        XCTAssertEqual(self.sentDiagnostics(0).map(\.trigger), ["login"])
        XCTAssertFalse(self.diagnosticsQueue().pendingLogin)
    }

    func testALoginWaitsForTheSwitch() {
        self.setLoginMarker()
        self.clearAppConfiguration()
        self.makeContext()
        self.assertNone(Self.D, "a login went while the switch was unknown")
        XCTAssertTrue(self.diagnosticsQueue().pendingLogin)

        self.diagnosticsOn()
        XCTAssertTrue(self.server.waitForRequest(Self.D), "the login was not sent once the switch was known")
        XCTAssertEqual(self.sentDiagnostics(0).map(\.trigger), ["login"])
    }

    func testALoginWithTheSwitchOffIsDropped() {
        self.setLoginMarker()
        self.makeContext()
        self.fixture.eventually {
            return !self.diagnosticsQueue().pendingLogin
        }
        self.assertNone(Self.D, "a login went with the switch off")
        XCTAssertEqual(self.diagnosticsQueue().events, [])
    }

    func testTheSwitchTurningOnSendsTheQueue() {
        let nowSeconds = self.nowSeconds
        let _ = self.fixture.wait(updateSimBindDiagnosticsQueue(postbox: self.fixture.postbox, { queue in
            var queue = queue
            queue.events = [SimDiagnosticEvent(eventId: "00000000000000a1", trigger: .resume, network: .wifi, clientDate: nowSeconds)]
            return queue
        }))
        self.makeContext()
        self.assertNone(Self.D, "a diagnostics call went with the switch off")

        self.diagnosticsOn()
        XCTAssertTrue(self.server.waitForRequest(Self.D), "the switch turning on did not send the queue")
        XCTAssertEqual(self.sentDiagnostics(0).map(\.eventId), ["00000000000000a1"])
    }
}
