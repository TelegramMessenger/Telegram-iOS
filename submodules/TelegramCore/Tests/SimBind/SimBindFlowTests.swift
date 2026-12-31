import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding (India), Part 3: binding and verifying (`SimBindFlows`, spec F). Outcomes come from the state the answer
/// applied, never from the call's success. The UI switches stay off here unless a test turns them on, so routine
/// reports keep quiet.
final class SimBindFlowTests: SimBindContextTestCase {
    static let requestNative = "account.requestSimBindNative"
    static let confirmNative = "account.confirmSimBindNative"
    static let requestOutbound = "account.requestSimBindOutbound"
    static let confirmOutbound = "account.confirmSimBindOutbound"
    static let requestCode = "account.requestSimBind"
    static let confirmCode = "account.confirmSimBind"

    override func setUp() {
        super.setUp()
        self.setSwitches(enabled: false)
    }

    // MARK: - Helpers

    func flows(_ f: @escaping (SimBindFlows) -> Void) {
        guard let context = self.context else {
            XCTFail("no context")
            return
        }
        context.withFlows(f)
        // The flows run on the context's queue: wait for this call, or a first look at the flow can still read it idle,
        // as if it had not been started.
        context.queueForTesting.sync {}
    }

    func progress() -> EngineSimBindProgress? {
        guard let context = self.context else {
            return nil
        }
        return self.fixture.wait(context.flowProgress |> take(1))
    }

    func waitForFlow(_ matches: @escaping (EngineSimBindFlowState) -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        self.fixture.eventually(file: file, line: line) {
            guard let flow = self.progress()?.flow else {
                return false
            }
            return matches(flow)
        }
    }

    var remoteNow: Int32 {
        return self.network.getApproximateRemoteTimestamp()
    }

    func nonce(_ value: String, expiresIn seconds: Int32 = 300) -> ScriptedAnswer {
        return .result(Api.account.SimBindNonce.simBindNonce(.init(nonce: value, expires: self.remoteNow + seconds)))
    }

    func challenge(_ token: String, expiresIn seconds: Int32 = 120) -> ScriptedAnswer {
        return .result(Api.account.SimBindChallenge.simBindChallenge(.init(token: token, expires: self.remoteNow + seconds, numbers: ["+919000000000"])))
    }

    func payloads(_ name: String) -> [Data] {
        return self.server.requests.filter { $0.name == name }.map(\.payload)
    }

    /// A TL string at `offset`: its value and the offset after its padding.
    func tlString(_ data: Data, at offset: Int) -> (String, Int) {
        let bytes = [UInt8](data)
        var length = Int(bytes[offset])
        var start = offset + 1
        if length == 254 {
            length = Int(bytes[offset + 1]) | (Int(bytes[offset + 2]) << 8) | (Int(bytes[offset + 3]) << 16)
            start = offset + 4
        }
        let value = String(decoding: bytes[start ..< start + length], as: UTF8.self)
        var end = start + length
        while (end - offset) % 4 != 0 {
            end += 1
        }
        return (value, end)
    }

    /// `account.confirmSimBindNative`'s nonce and status.
    func nativeConfirmation(_ payload: Data) -> (String, Api.InputSimStatus.Cons_inputSimStatus)? {
        let (nonce, end) = self.tlString(payload, at: 4)
        guard let status = Api.parse(Buffer(data: payload.subdata(in: end ..< payload.count))) as? Api.InputSimStatus else {
            return nil
        }
        switch status {
        case let .inputSimStatus(data):
            return (nonce, data)
        }
    }

    func saveLineage(lastSeq: Int64) {
        let _ = self.fixture.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindLineage, value: PreferencesEntry(SavedSimBindLineage(lastSeq: lastSeq)))
        }
    }

    // MARK: - Verify Now, Allow

    func testVerifyNowReportsFreshRecovery() {
        let earlier: Int64 = 2_000_000_000_000
        self.saveLineage(lastSeq: earlier)
        self.saveState(flags: Self.mainDevice | Self.restrictedBit)
        self.makeContext()
        self.flows { $0.startReport(allow: false) }

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        let status = self.reportedStatus()
        XCTAssertEqual(status?.trigger, "recovery")
        XCTAssertEqual((status?.flags ?? 0) & (1 << 0), 1 << 0, "Verify Now's check is not fresh")
        XCTAssertGreaterThan(status?.seq ?? 0, earlier)
        XCTAssertEqual(self.checker.calls, [true])
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.waitForFlow { $0 == .done(.verified) }
    }

    func testAllowReportsPermissionResultAndPrompted() {
        self.checker.observation = SimCheckObservation(authorization: .authorized, authorizationBefore: .notAuthorized, hint: .availableHigh, interactive: true, checkDate: 5)
        self.makeContext()
        self.flows { $0.startReport(allow: true) }

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        let status = self.reportedStatus()
        XCTAssertEqual(status?.trigger, "permission_result")
        XCTAssertEqual((status?.flags ?? 0) & (1 << 8), 1 << 8, "permission_prompted is not set")
        XCTAssertEqual((status?.flags ?? 0) & (1 << 0), 1 << 0)
    }

    func testAMatchedReportTheServerDidNotTakeEscalates() {
        self.makeContext()
        self.flows { $0.startReport(allow: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice, prompt: .simBindPromptBind))))
        self.waitForFlow { $0 == .done(.needsMore) }
        XCTAssertEqual(self.progress()?.escalated, true)

        self.flows { $0.startReport(allow: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus, count: 2))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.waitForFlow { $0 == .done(.verified) }
        XCTAssertEqual(self.progress()?.escalated, false, "a verified report did not clear the escalation")
    }

    func testADeclinedPromptIsExplained() {
        self.checker.observation = SimCheckObservation(authorization: .notAuthorized, authorizationBefore: .notAuthorized, hint: nil, interactive: true, checkDate: 5)
        self.makeContext()
        self.flows { $0.startReport(allow: true) }
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice, prompt: .simBindPromptPermission))))
        self.waitForFlow { $0 == .failed(.permissionDenied) }
        XCTAssertEqual(self.progress()?.escalated, false)
    }

    // MARK: - Flow C

    func testNativeOrderIsNonceCheckSeqConfirm() {
        let earlier: Int64 = 2_000_000_000_000
        self.saveLineage(lastSeq: earlier)
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        XCTAssertTrue(self.server.waitForRequest(Self.requestNative))
        XCTAssertEqual(self.checker.calls, [], "the check ran before the nonce")
        XCTAssertTrue(self.server.release(Self.requestNative, with: self.nonce("n1")))
        XCTAssertTrue(self.server.waitForRequest(Self.confirmNative))
        XCTAssertEqual(self.server.requestNames, [Self.requestNative, Self.confirmNative])
        XCTAssertEqual(self.checker.calls, [true])
        guard let (nonce, status) = self.nativeConfirmation(self.payloads(Self.confirmNative)[0]) else {
            XCTFail("the confirmation does not decode")
            return
        }
        XCTAssertEqual(nonce, "n1")
        XCTAssertEqual(status.trigger, "bind")
        XCTAssertGreaterThan(status.seq, earlier)
        XCTAssertEqual(status.flags & (1 << 0), 1 << 0)
        if case .simMatchStatusMatched = status.status {
        } else {
            XCTFail("status \(status.status)")
        }

        XCTAssertTrue(self.server.release(Self.confirmNative, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
    }

    func testASlowCheckGetsANewNonceOnce() {
        self.checker.checkDuration = 0.3
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.requestNative, self.nonce("n2"))
        self.makeContext(timings: SimBindTimings(nativeRecheckAfter: 0.1))
        self.flows { $0.startNative(fallBackToSms: false) }

        XCTAssertTrue(self.server.waitForRequest(Self.confirmNative))
        XCTAssertEqual(self.count(Self.requestNative), 2)
        XCTAssertEqual(self.checker.calls.count, 2)
        XCTAssertEqual(self.nativeConfirmation(self.payloads(Self.confirmNative)[0])?.0, "n2")
    }

    func testANonEligibleNativeCheckSendsNothing() {
        self.checker.observation = SimCheckObservation(authorization: .authorized, authorizationBefore: .authorized, hint: .unavailableHigh, interactive: true, checkDate: 5)
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        self.waitForFlow { $0 == .failed(.unsupportedHere) }
        self.assertNone(Self.confirmNative, "a non-eligible check was confirmed")
    }

    func testStoreFailedRetriesTheIdenticalConfirmationTwice() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_STORE_FAILED"))
        self.server.on(Self.getSimBindState, .result(self.stateUpdates(flags: Self.requiredBit)))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_STORE_FAILED"))
        self.server.on(Self.getSimBindState, .result(self.stateUpdates(flags: Self.requiredBit)))
        self.server.on(Self.confirmNative, .result(self.stateUpdates(flags: Self.mainDevice)))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
        let confirmations = self.payloads(Self.confirmNative)
        XCTAssertEqual(confirmations.count, 3)
        XCTAssertEqual(Set(confirmations).count, 1, "a retry changed the confirmation")
        XCTAssertEqual(self.server.requestNames, [Self.requestNative, Self.confirmNative, Self.getSimBindState, Self.confirmNative, Self.getSimBindState, Self.confirmNative])
    }

    func testStoreFailedOnTheMainDeviceIsDone() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_STORE_FAILED"))
        self.server.on(Self.getSimBindState, .result(self.stateUpdates(flags: Self.mainDevice)))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
        XCTAssertEqual(self.count(Self.confirmNative), 1)
    }

    func testNativeUnavailableContinuesWithSms() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_UNAVAILABLE"))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        XCTAssertTrue(self.server.waitForRequest(Self.requestOutbound), "native unavailable did not continue with an SMS")
        XCTAssertEqual(self.progress()?.unavailableWays.contains(.native), true)
        XCTAssertTrue(self.server.release(Self.requestOutbound, with: self.challenge("t1")))
        self.waitForFlow { flow in
            if case let .waitingForSms(challenge) = flow {
                return challenge.token == "t1" && !challenge.polling
            }
            return false
        }
    }

    func testStrongPrimaryExistsOnMakeMainContinuesWithSms() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_STRONG_PRIMARY_EXISTS"))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: true) }

        XCTAssertTrue(self.server.waitForRequest(Self.requestOutbound), "Make Main did not continue with an SMS")
    }

    func testStrongPrimaryExistsOnConfirmFails() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_STRONG_PRIMARY_EXISTS"))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        self.waitForFlow { $0 == .failed(.strongPrimaryExists) }
        XCTAssertEqual(self.count(Self.requestOutbound), 0)
    }

    func testARoutineTriggerDuringAFlowIsDropped() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.setSwitches(enabled: true)
        let lastReport = self.nowSeconds
        let _ = self.fixture.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindLineage, value: PreferencesEntry(SavedSimBindLineage(lastRoutineReportAt: lastReport)))
        }
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "no switch-on probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.server.flush()

        self.flows { $0.startNative(fallBackToSms: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.requestNative))
        foreground.set(false)
        self.advance(3700)
        foreground.set(true)

        self.assertNone(Self.reportSimStatus, "a routine report went during a flow")
    }

    func testAnotherDeviceBecomingMainIsReported() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .result(self.stateUpdates(flags: Self.boundBit | Self.requiredBit)))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        self.waitForFlow { $0 == .done(.anotherIsMainDevice) }
    }

    func testASuccessWithoutAStateProbesForTheOutcome() {
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .result(StateSyncApi.updates([], date: self.baseDate, seq: 0)))
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "a success without a state did not probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
    }

    // MARK: - Flow B

    /// Starts Flow B, answers its challenge and reports the composer sent. The challenge.
    func startPolling(expiresIn seconds: Int32 = 120, file: StaticString = #filePath, line: UInt = #line) -> EngineSimBindSmsChallenge? {
        self.flows { $0.startOutbound() }
        XCTAssertTrue(self.server.waitForRequest(Self.requestOutbound), file: file, line: line)
        XCTAssertTrue(self.server.release(Self.requestOutbound, with: self.challenge("t1", expiresIn: seconds)), file: file, line: line)
        var result: EngineSimBindSmsChallenge?
        self.fixture.eventually(file: file, line: line) {
            if case let .waitingForSms(challenge) = self.progress()?.flow {
                result = challenge
                return true
            }
            return false
        }
        guard let challenge = result else {
            return nil
        }
        XCTAssertEqual(challenge.token, "t1", file: file, line: line)
        XCTAssertEqual(challenge.number, "+919000000000", file: file, line: line)
        XCTAssertFalse(challenge.polling, file: file, line: line)
        self.flows { $0.composerFinished(presentationId: challenge.presentationId, sent: true) }
        return challenge
    }

    func testOutboundPollsUntilTheStateSaysMainDevice() {
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_NOT_RECEIVED"))
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_NOT_RECEIVED"))
        self.server.on(Self.confirmOutbound, .result(self.stateUpdates(flags: Self.mainDevice)))
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        let _ = self.startPolling()

        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
        XCTAssertEqual(self.count(Self.confirmOutbound), 3)
        XCTAssertEqual(self.tlString(self.payloads(Self.confirmOutbound)[0], at: 4).0, "t1")
    }

    func testACancelledComposerDoesNotPoll() {
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        self.flows { $0.startOutbound() }
        XCTAssertTrue(self.server.waitForRequest(Self.requestOutbound))
        XCTAssertTrue(self.server.release(Self.requestOutbound, with: self.challenge("t1")))
        var presentationId: Int64?
        self.fixture.eventually {
            if case let .waitingForSms(challenge) = self.progress()?.flow {
                presentationId = challenge.presentationId
                return true
            }
            return false
        }
        self.flows { $0.composerFinished(presentationId: presentationId ?? 0, sent: false) }

        self.assertNone(Self.confirmOutbound, "a cancelled composer polled")
        if case let .waitingForSms(challenge) = self.progress()?.flow {
            XCTAssertFalse(challenge.polling)
        } else {
            XCTFail("the flow left waitingForSms")
        }
    }

    func testAnExpiredChallengeIsNeverSentAgain() {
        self.server.always(Self.confirmOutbound, { _ in .error(code: 400, text: "SIM_BIND_NOT_RECEIVED") })
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        let _ = self.startPolling(expiresIn: 1)

        self.waitForFlow { $0 == .failed(.smsExpired) }
        let sent = self.count(Self.confirmOutbound)
        XCTAssertGreaterThan(sent, 0)
        self.assertNone(Self.confirmOutbound, beyond: sent, "an expired token was sent")
    }

    func testSenderMismatchKeepsTheChallenge() {
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_SENDER_MISMATCH"))
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        let _ = self.startPolling()

        self.waitForFlow { $0 == .failed(.senderMismatch) }
        self.assertNone(Self.confirmOutbound, beyond: 1, "polling went on after a sender mismatch")
    }

    func testSendAgainReusesTheTokenWithANewPresentation() {
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_SENDER_MISMATCH"))
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        guard let first = self.startPolling() else {
            return
        }
        self.waitForFlow { $0 == .failed(.senderMismatch) }

        self.flows { $0.reopenComposer() }

        self.waitForFlow { flow in
            if case let .waitingForSms(challenge) = flow {
                return challenge.token == first.token && challenge.presentationId != first.presentationId && !challenge.polling
            }
            return false
        }
        XCTAssertEqual(self.count(Self.requestOutbound), 1, "Send Again asked for a new challenge")
    }

    func testSendAgainAfterExpiryDoesNotReuse() {
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_SENDER_MISMATCH"))
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        let _ = self.startPolling(expiresIn: 1)
        self.waitForFlow { $0 == .failed(.senderMismatch) }
        Thread.sleep(forTimeInterval: 1.2)

        self.flows { $0.reopenComposer() }

        self.waitForFlow { $0 == .failed(.smsExpired) }
        XCTAssertEqual(self.count(Self.requestOutbound), 1)
        XCTAssertEqual(self.count(Self.confirmOutbound), 1)
    }

    func testAPushedMainDeviceStateEndsThePolling() {
        self.server.always(Self.confirmOutbound, { _ in .error(code: 400, text: "SIM_BIND_NOT_RECEIVED") })
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.2))
        let _ = self.startPolling()
        XCTAssertTrue(self.server.waitForRequest(Self.confirmOutbound))

        self.server.push(self.stateUpdates(flags: Self.mainDevice))

        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
        let sent = self.count(Self.confirmOutbound)
        self.assertNone(Self.confirmOutbound, beyond: sent, "polling went on after the state said main device")
    }

    // MARK: - A rebind of a main device the server froze

    func lastFreshState() -> SimBindState? {
        guard let context = self.context else {
            return nil
        }
        return self.fixture.wait(Signal<SimBindState?, NoError> { subscriber in
            context.queueForTesting.async {
                subscriber.putNext(context.lastFreshState)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }) ?? nil
    }

    /// This iPhone is the main device and the server froze it: the saved state's launch probe answered so before a flow.
    func makeContextOnAFrozenMainDevice(timings: SimBindTimings) {
        self.saveState(flags: Self.mainDevice | Self.restrictedBit)
        self.makeContext(timings: timings)
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit))))
        self.fixture.eventually {
            return self.lastFreshState() != nil
        }
    }

    /// A flow that has ended (neither checking nor waiting for the SMS). It starts on the context's queue, so it can still be idle here.
    func waitForTheFlowToEnd(file: StaticString = #filePath, line: UInt = #line) -> EngineSimBindFlowState? {
        self.waitForFlow({ flow in
            switch flow {
            case .idle, .checking, .waitingForSms:
                return false
            default:
                return true
            }
        }, file: file, line: line)
        return self.progress()?.flow
    }

    func testStoreFailedOnAFrozenMainDeviceConfirmsAgain() {
        self.makeContextOnAFrozenMainDevice(timings: SimBindTimings(pushWait: 3.0))
        self.server.on(Self.requestNative, self.nonce("n1"))
        self.server.on(Self.confirmNative, .error(code: 400, text: "SIM_BIND_STORE_FAILED"))
        self.server.on(Self.getSimBindState, .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit)))
        self.server.on(Self.confirmNative, .result(self.stateUpdates(flags: Self.mainDevice)))
        self.flows { $0.startNative(fallBackToSms: false) }

        XCTAssertEqual(self.waitForTheFlowToEnd(), .done(.thisIsMainDevice))
        XCTAssertEqual(self.count(Self.confirmNative), 2, "a state that still froze the main device was taken for the binding")
    }

    func testAPushThatStillFreezesTheMainDeviceDoesNotEndThePolling() {
        self.makeContextOnAFrozenMainDevice(timings: SimBindTimings(outboundPoll: 0.2))
        self.server.always(Self.confirmOutbound, { _ in .error(code: 400, text: "SIM_BIND_NOT_RECEIVED") })
        let _ = self.startPolling()
        XCTAssertTrue(self.server.waitForRequest(Self.confirmOutbound))

        self.server.push(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit))
        Thread.sleep(forTimeInterval: 0.5)
        guard case let .waitingForSms(challenge)? = self.progress()?.flow else {
            XCTFail("a pushed state that still froze the main device ended the polling: \(String(describing: self.progress()?.flow))")
            return
        }
        XCTAssertTrue(challenge.polling)

        self.server.push(self.stateUpdates(flags: Self.mainDevice))
        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
    }

    func testTokenInvalidOnAFrozenMainDeviceIsNotDone() {
        self.makeContextOnAFrozenMainDevice(timings: SimBindTimings(outboundPoll: 0.1))
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_TOKEN_INVALID"))
        self.server.on(Self.getSimBindState, .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit)))
        let _ = self.startPolling()

        XCTAssertEqual(self.waitForTheFlowToEnd(), .failed(.failed), "a state that still froze the main device was taken for the binding")
    }

    /// Before any fresh state in this process (the launch probe failed), the saved one says what the device was.
    func testTheSavedStateSaysTheDeviceWasMainBeforeAFreshOne() {
        self.saveState(flags: Self.mainDevice | Self.restrictedBit)
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .error(code: 400, text: "SOME_ERROR")))
        self.server.on(Self.confirmOutbound, .error(code: 400, text: "SIM_BIND_TOKEN_INVALID"))
        self.server.always(Self.getSimBindState, { _ in .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit)) })
        let _ = self.startPolling()

        XCTAssertEqual(self.waitForTheFlowToEnd(), .failed(.failed), "the saved state was not taken for the state the flow began in")
    }

    func testCloseDuringAFlowStopsIt() {
        self.server.always(Self.confirmOutbound, { _ in .error(code: 400, text: "SIM_BIND_NOT_RECEIVED") })
        self.makeContext(timings: SimBindTimings(outboundPoll: 0.1))
        let _ = self.startPolling()
        XCTAssertTrue(self.server.waitForRequest(Self.confirmOutbound))

        self.network.closeForRemovedAccount()

        self.waitForFlow { flow in
            switch flow {
            case .idle, .failed:
                return true
            default:
                return false
            }
        }
        let sent = self.count(Self.confirmOutbound)
        self.assertNone(Self.confirmOutbound, beyond: sent, "a request went out after the close")
    }

    // MARK: - Flow A

    func testTheCodeFlowSendsNoSimOrStatus() {
        self.makeContext()
        self.flows { $0.requestCode() }
        XCTAssertTrue(self.server.waitForRequest(Self.requestCode))
        XCTAssertTrue(self.server.release(Self.requestCode, with: .result(Api.auth.SentCode.sentCode(.init(flags: 0, type: .sentCodeTypeSms(.init(length: 5)), phoneCodeHash: "hash", nextType: nil, timeout: nil)))))
        self.waitForFlow { flow in
            if case .codeSent = flow {
                return true
            }
            return false
        }

        self.flows { $0.confirmCode("12345") }

        XCTAssertTrue(self.server.waitForRequest(Self.confirmCode))
        let payload = self.payloads(Self.confirmCode)[0]
        let flags = payload.subdata(in: 4 ..< 8).withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(as: Int32.self)) }
        XCTAssertEqual(flags, 0, "the code flow sent a SIM or a status")
        XCTAssertEqual(self.tlString(payload, at: 8).0, "hash")
        XCTAssertTrue(self.server.release(Self.confirmCode, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
    }

    func testAnInvalidCodeCanBeEnteredAgain() {
        self.server.on(Self.requestCode, .result(Api.auth.SentCode.sentCode(.init(flags: 0, type: .sentCodeTypeSms(.init(length: 5)), phoneCodeHash: "hash", nextType: nil, timeout: nil))))
        self.server.on(Self.confirmCode, .error(code: 400, text: "PHONE_CODE_INVALID"))
        self.server.on(Self.confirmCode, .result(self.stateUpdates(flags: Self.mainDevice)))
        self.makeContext()
        self.flows { $0.requestCode() }
        self.waitForFlow { flow in
            if case .codeSent = flow {
                return true
            }
            return false
        }
        self.flows { $0.confirmCode("11111") }
        self.waitForFlow { $0 == .failed(.invalidCode) }

        self.flows { $0.confirmCode("12345") }

        self.waitForFlow { $0 == .done(.thisIsMainDevice) }
        XCTAssertEqual(self.count(Self.requestCode), 1)
    }

    func testCancelStopsTheFlow() {
        self.makeContext()
        self.flows { $0.startNative(fallBackToSms: false) }
        XCTAssertTrue(self.server.waitForRequest(Self.requestNative))

        self.flows { $0.cancel() }
        // Disposed with the flow, unless the answer gets there first: either way it must not confirm.
        self.server.release(Self.requestNative, with: self.nonce("n1"))

        self.waitForFlow { $0 == .idle }
        self.assertNone(Self.confirmNative, "a cancelled flow confirmed")
    }
}
