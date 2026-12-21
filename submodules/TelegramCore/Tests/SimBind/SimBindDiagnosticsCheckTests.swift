import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding Part 4: the events of iOS checks (routine reports, Verify, Flow C), of SMS and code attempts, and the
/// last server outcome they carry. The diagnostics switch is on and the UI switch off (no UI probes).
///
/// Flow answers carry states of a device that is not the main one, so that no launch report joins in.
final class SimBindDiagnosticsCheckTests: SimBindContextTestCase {
    private typealias Event = Api.InputSimBindDiagnosticEvent.Cons_inputSimBindDiagnosticEvent

    private static let D = SimBindContextTestCase.reportDiagnostics
    private static let requestNative = "account.requestSimBindNative"
    private static let confirmNative = "account.confirmSimBindNative"
    private static let requestOutbound = "account.requestSimBindOutbound"
    private static let confirmOutbound = "account.confirmSimBindOutbound"
    private static let free: Int32 = SimBindContextTestCase.requiredBit
    private static let restricted: Int32 = SimBindContextTestCase.requiredBit | SimBindContextTestCase.restrictedBit

    /// Diagnostics calls answered so far by `events(atLeast:)`.
    private var answeredCalls = 0

    override func setUp() {
        super.setUp()
        self.setSwitches(enabled: false, diagnostics: true)
    }

    // MARK: - Helpers

    private func emptyUpdates() -> Api.Updates {
        return StateSyncApi.updates([], date: self.baseDate, seq: 0)
    }

    /// Answers each diagnostics call as it comes (with `answer`, else no updates) until `count` events were sent in all
    /// (or `timeout`), and returns the events sent since the last call of this.
    private func events(atLeast count: Int, answer: Api.Updates? = nil, timeout: Double = 5.0, file: StaticString = #filePath, line: UInt = #line) -> [Event] {
        var result: [Event] = []
        let deadline = Date().addingTimeInterval(timeout)
        while result.count < count {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0.0, self.server.waitForRequest(Self.D, count: self.answeredCalls + 1, timeout: remaining) else {
                XCTFail("\(result.count) diagnostics events sent, \(count) expected", file: file, line: line)
                return result
            }
            result.append(contentsOf: self.sentDiagnostics(self.answeredCalls, file: file, line: line))
            self.answeredCalls += 1
            self.server.release(Self.D, with: .result(answer ?? self.emptyUpdates()))
        }
        return result
    }

    private func flows(_ f: @escaping (SimBindFlows) -> Void) {
        guard let context = self.context else {
            XCTFail("no context")
            return
        }
        context.withFlows(f)
    }

    private func flowState() -> EngineSimBindFlowState? {
        guard let context = self.context else {
            return nil
        }
        return self.fixture.wait(context.flowProgress |> take(1))?.flow
    }

    private func waitForFlow(file: StaticString = #filePath, line: UInt = #line, _ matches: @escaping (EngineSimBindFlowState) -> Bool) {
        self.fixture.eventually(file: file, line: line) {
            guard let flow = self.flowState() else {
                return false
            }
            return matches(flow)
        }
    }

    private func nonce(_ value: String) -> ScriptedAnswer {
        return .result(Api.account.SimBindNonce.simBindNonce(.init(nonce: value, expires: self.network.getApproximateRemoteTimestamp() + 300)))
    }

    private func challenge(_ token: String) -> ScriptedAnswer {
        return .result(Api.account.SimBindChallenge.simBindChallenge(.init(token: token, expires: self.network.getApproximateRemoteTimestamp() + 120, numbers: ["+919000000000"])))
    }

    /// Flow B up to the composer reported sent: the polling runs.
    private func startPolling(file: StaticString = #filePath, line: UInt = #line) {
        self.flows { $0.startOutbound() }
        XCTAssertTrue(self.server.waitForRequest(Self.requestOutbound), file: file, line: line)
        XCTAssertTrue(self.server.release(Self.requestOutbound, with: self.challenge("t1")), file: file, line: line)
        var presentationId: Int64?
        self.fixture.eventually(file: file, line: line) {
            if case let .waitingForSms(challenge) = self.flowState() {
                presentationId = challenge.presentationId
                return true
            }
            return false
        }
        self.flows { $0.composerFinished(presentationId: presentationId ?? 0, sent: true) }
    }

    /// The launch report of a main device, answered with `answer`.
    private func launchReport(foreground: Signal<Bool, NoError> = .single(true), diagnosticsForeground: Signal<Bool?, NoError>? = nil, answer: ScriptedAnswer? = nil, file: StaticString = #filePath, line: UInt = #line) {
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground, diagnosticsForeground: diagnosticsForeground)
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "no launch report", file: file, line: line)
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: answer ?? .result(self.stateUpdates(flags: Self.mainDevice))), file: file, line: line)
    }

    // MARK: - Routine reports

    func testALaunchReportRecordsAForegroundCheck() {
        self.launchReport()
        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.trigger, "foreground")
        XCTAssertEqual(events.first?.reason, "bound_ready")
        XCTAssertNotNil(events.first?.checkDurationMs)
        XCTAssertEqual(events.first?.lastServerOutcome, "ok")
        XCTAssertNil(events.first?.backgroundSeconds)
    }

    func testABackgroundLaunchReportIsBackground() {
        self.launchReport(foreground: .single(false))
        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.trigger, "background")
        XCTAssertNil(events.first?.backgroundSeconds)
    }

    /// As in the app: the account's foreground is unknown until the app first says (`AccountApplicationInForeground`),
    /// and the launch report's check can start before that.
    func testAColdForegroundLaunchIsForegroundWithoutBackgroundSeconds() {
        let foreground = ValuePromise<Bool?>(nil, ignoreRepeated: true)
        self.saveState(flags: Self.mainDevice)
        self.makeContext(diagnosticsForeground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "no launch report")
        foreground.set(true)
        self.context?.queueForTesting.sync {}
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))

        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.trigger, "foreground")
        XCTAssertNil(events.first?.backgroundSeconds, "a cold launch had a time in the background")
    }

    func testTheAppStateAfterTheUnknownAddsNoBackgroundSeconds() {
        self.launchReport(diagnosticsForeground: Signal<Bool?, NoError>.single(nil) |> then(Signal<Bool?, NoError>.single(true)))
        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.trigger, "foreground")
        XCTAssertNil(events.first?.backgroundSeconds, "the unknown start was taken for a time in the background")
    }

    func testACheckSavedBeforeTheAppStateIsKnownWaitsForIt() {
        let foreground = ValuePromise<Bool?>(nil, ignoreRepeated: true)
        self.launchReport(diagnosticsForeground: foreground.get())
        self.assertNone(Self.D, "a check went before the app's state was known")

        foreground.set(true)
        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.trigger, "foreground")
    }

    func testAResumeReportCarriesBackgroundSeconds() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.launchReport(foreground: foreground.get())
        let _ = self.events(atLeast: 1)
        self.fixture.eventually {
            return self.lineage()?.lastRoutineReportAt != nil
        }

        foreground.set(false)
        // The edge reaches the context's queue asynchronously: the clock moves once it has.
        self.context?.queueForTesting.sync {}
        self.advance(7_200)
        foreground.set(true)
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus, count: 2), "no resume report")
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))

        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.trigger, "resume")
        XCTAssertEqual(events.first?.backgroundSeconds, 7_200)
    }

    func testTheCheckDurationIsMeasured() {
        self.checker.checkDuration = 0.2
        self.launchReport()
        let events = self.events(atLeast: 1)
        XCTAssertGreaterThanOrEqual(events.first?.checkDurationMs ?? 0, 150)
    }

    func testACheckThatThrowsRecordsApiError() {
        self.checker.observation = SimCheckObservation(authorization: nil, authorizationBefore: nil, hint: nil, interactive: false, checkDate: 0)
        self.saveState(flags: Self.mainDevice)
        self.makeContext()

        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.reason, "api_error")
        XCTAssertEqual(self.count(Self.reportSimStatus), 0, "a check that threw was reported")
    }

    func testAReportErrorSetsTheOutcome() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.launchReport(foreground: foreground.get(), answer: .error(code: 400, text: "SIM_BIND_STATUS_INVALID"))
        XCTAssertEqual(self.events(atLeast: 1).first?.lastServerOutcome, "error:SIM_BIND_STATUS_INVALID")

        foreground.set(false)
        self.advance(3_700)
        foreground.set(true)
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus, count: 2), "no resume report")
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .error(code: 500, text: "INTERNAL")))
        XCTAssertEqual(self.events(atLeast: 1).first?.lastServerOutcome, "error:INTERNAL")
    }

    func testAReportFloodLeavesDiagnosticsAlone() {
        self.launchReport(answer: .error(code: 420, text: "FLOOD_WAIT_600"))
        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.lastServerOutcome, "error:FLOOD_WAIT_600")
    }

    /// A due `next_check` saved within the hour of the last routine report (so that no launch report joins in).
    private func dueTokenWithinTheHour() -> Int32 {
        let now = self.nowSeconds
        let _ = self.fixture.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindLineage, value: PreferencesEntry(SavedSimBindLineage(lastRoutineReportAt: now)))
        }
        let token = now - 10
        self.saveState(flags: Self.mainDevice, nextCheck: token)
        return token
    }

    /// A due `next_check` is checked once per value (the Part 3 design), also when iOS throws: every diagnostics answer
    /// carries the state with the same token, and its check event is sent, so checking it again on each answer loops
    /// for as long as iOS throws (seen on the test server, 2026-12-20).
    func testADueTokenWhoseCheckThrewIsNotCheckedAgainOnTheDiagnosticsAnswer() {
        self.checker.observation = SimCheckObservation(authorization: nil, authorizationBefore: nil, hint: nil, interactive: false, checkDate: 0)
        let token = self.dueTokenWithinTheHour()
        self.makeContext()

        XCTAssertEqual(self.events(atLeast: 1, answer: self.stateUpdates(flags: Self.mainDevice, nextCheck: token)).first?.reason, "api_error")
        self.assertNone(Self.D, beyond: 1, within: 0.5, "the diagnostics answer's state checked the due token again")
        XCTAssertEqual(self.checker.calls.count, 1)
        self.fixture.eventually {
            return self.lineage()?.handledDueToken == token
        }
    }

    /// The same for a report the server refused: its event's answer does not report the token again.
    func testADueTokenWhoseReportFailedIsNotReportedAgainOnTheDiagnosticsAnswer() {
        let token = self.dueTokenWithinTheHour()
        self.makeContext()
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "no daily report")
        XCTAssertEqual(self.reportedStatus()?.trigger, "daily")
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .error(code: 500, text: "INTERNAL")))

        XCTAssertEqual(self.events(atLeast: 1, answer: self.stateUpdates(flags: Self.mainDevice, nextCheck: token)).count, 1)
        self.assertNone(Self.reportSimStatus, beyond: 1, within: 0.5, "the diagnostics answer's state reported the due token again")
        self.fixture.eventually {
            return self.lineage()?.handledDueToken == token
        }
    }

    // MARK: - Flows

    func testVerifyRecordsARecoveryCheck() {
        self.makeContext()
        self.flows { $0.startReport(allow: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.free))))
        self.waitForFlow { flow in
            if case .checking = flow {
                return false
            }
            return true
        }

        let events = self.events(atLeast: 1)
        self.assertNone(Self.D, beyond: self.answeredCalls, "Verify recorded more than its check")
        XCTAssertEqual(events.map(\.trigger), ["recovery"])
        XCTAssertEqual(events.first?.reason, "bound_ready")
        XCTAssertEqual(events.first?.lastServerOutcome, "ok")
    }

    func testFlowCRecordsOneBindCheck() {
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.requestNative))
        XCTAssertTrue(self.server.release(Self.requestNative, with: self.nonce("n1")))
        XCTAssertTrue(self.server.waitForRequest(Self.confirmNative))
        XCTAssertTrue(self.server.release(Self.confirmNative, with: .result(self.stateUpdates(flags: Self.free))))

        let events = self.events(atLeast: 1)
        self.assertNone(Self.D, beyond: self.answeredCalls, "Flow C recorded more than its check")
        XCTAssertEqual(events.map(\.trigger), ["bind"])
        XCTAssertEqual(events.first?.reason, "bound_ready")
    }

    func testAFlowCFallbackRecordsTheCheckAndTheSms() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_UNAVAILABLE"))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        let check = self.events(atLeast: 1)
        XCTAssertEqual(check.first?.trigger, "bind")
        XCTAssertEqual(check.first?.reason, "bound_ready")
        XCTAssertEqual(check.first?.lastServerOutcome, "error:SIM_BIND_UNAVAILABLE")

        XCTAssertTrue(self.server.waitForRequest(Self.requestOutbound), "no SMS after native was unavailable")
        XCTAssertTrue(self.server.release(Self.requestOutbound, with: .error(code: 400, text: "SIM_BIND_UNAVAILABLE")))
        let sms = self.events(atLeast: 1)
        self.assertNone(Self.D, beyond: self.answeredCalls, "the fallback recorded more than the check and the SMS")
        XCTAssertEqual(sms.map(\.trigger), ["bind"])
        XCTAssertNil(sms.first?.reason)
        XCTAssertNil(sms.first?.checkDurationMs)
        XCTAssertEqual(check.count + sms.count, 2)
    }

    func testASenderMismatchIsNotTheEnd() {
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_SENDER_MISMATCH"))
        self.server.on(Self.confirmOutbound, .result(self.stateUpdates(flags: Self.mainDevice)))
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        self.startPolling()
        self.waitForFlow { $0 == .failed(.senderMismatch) }
        self.assertNone(Self.D, "a sender mismatch ended the attempt")

        self.flows { $0.reopenComposer() }
        var presentationId: Int64?
        self.fixture.eventually {
            if case let .waitingForSms(challenge) = self.flowState(), !challenge.polling {
                presentationId = challenge.presentationId
                return true
            }
            return false
        }
        self.flows { $0.composerFinished(presentationId: presentationId ?? 0, sent: true) }
        self.waitForFlow { $0 == .done(.thisIsMainDevice) }

        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.map(\.trigger), ["bind"])
        XCTAssertNil(events.first?.reason)
        // The answer's main-device state lets the launch report go now: answer it, and count only flow events.
        if self.server.waitForRequest(Self.reportSimStatus, timeout: 1.0) {
            XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
            let more = self.events(atLeast: 1)
            XCTAssertEqual(more.map(\.trigger), ["foreground"], "a second flow event")
        }
    }

    func testACancelledSmsRecordsNoFlowEvent() {
        self.makeContext()
        self.flows { $0.startOutbound() }
        XCTAssertTrue(self.server.waitForRequest(Self.requestOutbound))
        XCTAssertTrue(self.server.release(Self.requestOutbound, with: self.challenge("t1")))
        self.fixture.eventually {
            if case .waitingForSms = self.flowState() {
                return true
            }
            return false
        }

        self.flows { $0.cancel() }
        self.waitForFlow { $0 == .idle }
        self.assertNone(Self.D, "a cancelled SMS was recorded")
        XCTAssertEqual(self.diagnosticsQueue().events, [])
    }

    func testAVerifyAnswerClosesARestrictedEpisodeByTap() {
        self.makeContext()
        self.server.push(self.stateUpdates(flags: Self.restricted))
        let shown = self.events(atLeast: 1)
        XCTAssertEqual(shown.map(\.uiEvent), ["verify_shown"])
        let episodeId = shown.first?.correlationId
        XCTAssertNotNil(episodeId)

        self.flows { $0.startReport(allow: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.free))))

        let events = self.events(atLeast: 2)
        XCTAssertEqual(events.compactMap(\.uiEvent), ["cleared_tap"])
        XCTAssertEqual(events.map(\.trigger).sorted(), ["recovery", "recovery"])
        // The check ran in the episode its answer closed.
        XCTAssertEqual(events.map(\.correlationId), [episodeId, episodeId])
    }

    func testAnSmsThatLiftsAFreezeKeepsItsEpisode() {
        self.server.on(Self.confirmOutbound, .result(self.stateUpdates(flags: Self.free)))
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        self.server.push(self.stateUpdates(flags: Self.restricted))
        let shown = self.events(atLeast: 1)
        XCTAssertEqual(shown.map(\.uiEvent), ["verify_shown"])
        let episodeId = shown.first?.correlationId
        XCTAssertNotNil(episodeId)

        self.startPolling()
        self.waitForFlow { flow in
            if case .done = flow {
                return true
            }
            return false
        }
        let events = self.events(atLeast: 2)
        XCTAssertEqual(events.map(\.uiEvent), ["cleared_tap", nil])
        XCTAssertEqual(events.map(\.correlationId), [episodeId, episodeId])
    }

    func testTheAgeIsTakenBeforeTheAnswer() {
        self.makeContext()
        self.server.push(self.stateUpdates(flags: Self.free))
        self.fixture.eventually {
            return self.diagnosticsQueue().lastFreshStateAt != nil
        }
        self.advance(100)

        self.flows { $0.startReport(allow: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.free))))

        let events = self.events(atLeast: 1)
        XCTAssertEqual(events.first?.trigger, "recovery")
        XCTAssertEqual(events.first?.cachedStateAgeSeconds, 100)
    }
}
