import Foundation
import XCTest
import SimBindRules

private func observation(_ authorization: SimAuthorization?, before: SimAuthorization? = nil, hint: SimHint? = nil, interactive: Bool = false, checkDate: Int32 = 1_700_000_000) -> SimCheckObservation {
    return SimCheckObservation(authorization: authorization, authorizationBefore: before, hint: hint, interactive: interactive, checkDate: checkDate)
}

final class SimCheckTests: XCTestCase {
    func testAuthorizedAndAvailableIsMatched() {
        let high = simStatusReport(observation(.authorized, hint: .availableHigh))
        XCTAssertEqual(high, SimStatusReport(status: .matched, iosAuthStatus: "authorized", iosHint: "available_high", fresh: false, permissionPrompted: false, checkDate: 1_700_000_000))
        let low = simStatusReport(observation(.authorized, hint: .availableLow))
        XCTAssertEqual(low?.status, .matched)
        XCTAssertEqual(low?.iosHint, "available_low")
    }

    func testAuthorizedAndUnavailableIsUnsupported() {
        let high = simStatusReport(observation(.authorized, hint: .unavailableHigh))
        XCTAssertEqual(high?.status, .unsupported)
        XCTAssertEqual(high?.iosAuthStatus, "authorized")
        XCTAssertEqual(high?.iosHint, "unavailable_high")
        let low = simStatusReport(observation(.authorized, hint: .unavailableLow))
        XCTAssertEqual(low?.status, .unsupported)
        XCTAssertEqual(low?.iosHint, "unavailable_low")
    }

    func testAuthorizedWithoutAHintIsUnsupported() {
        let report = simStatusReport(observation(.authorized))
        XCTAssertEqual(report?.status, .unsupported)
        XCTAssertEqual(report?.iosAuthStatus, "authorized")
        XCTAssertNil(report?.iosHint)
    }

    func testNotAuthorizedIsNoPermissionNotDetermined() {
        let report = simStatusReport(observation(.notAuthorized))
        XCTAssertEqual(report?.status, .noPermission)
        XCTAssertEqual(report?.iosAuthStatus, "not_determined")
        XCTAssertNil(report?.iosHint)
    }

    func testRestrictedAndNotSupportedAreUnsupported() {
        let restricted = simStatusReport(observation(.restricted))
        XCTAssertEqual(restricted?.status, .unsupported)
        XCTAssertEqual(restricted?.iosAuthStatus, "restricted")
        let notSupported = simStatusReport(observation(.notSupported))
        XCTAssertEqual(notSupported?.status, .unsupported)
        XCTAssertEqual(notSupported?.iosAuthStatus, "not_supported")
    }

    func testAHintWithoutAuthorizationIsIgnored() {
        for authorization in [SimAuthorization.notAuthorized, .restricted, .notSupported] {
            let report = simStatusReport(observation(authorization, hint: .availableHigh))
            XCTAssertNil(report?.iosHint)
            XCTAssertNotEqual(report?.status, .matched)
        }
    }

    func testFreshFollowsInteractive() {
        XCTAssertEqual(simStatusReport(observation(.authorized, hint: .availableHigh, interactive: true))?.fresh, true)
        XCTAssertEqual(simStatusReport(observation(.authorized, hint: .availableHigh, interactive: false))?.fresh, false)
    }

    func testPermissionPromptedOnlyFromNotAuthorizedInteractively() {
        XCTAssertEqual(simStatusReport(observation(.authorized, before: .notAuthorized, hint: .availableHigh, interactive: true))?.permissionPrompted, true)
        XCTAssertEqual(simStatusReport(observation(.notAuthorized, before: .notAuthorized, interactive: true))?.permissionPrompted, true)
        XCTAssertEqual(simStatusReport(observation(.authorized, before: .authorized, hint: .availableHigh, interactive: true))?.permissionPrompted, false)
        XCTAssertEqual(simStatusReport(observation(.authorized, before: .notAuthorized, hint: .availableHigh, interactive: false))?.permissionPrompted, false)
    }

    func testAnObservationWithoutAuthorizationIsNotReported() {
        XCTAssertNil(simStatusReport(observation(nil, hint: .availableHigh, interactive: true)))
        XCTAssertFalse(simIsNativeEligible(observation(nil, hint: .availableHigh, interactive: true)))
    }

    func testNativeEligibility() {
        XCTAssertTrue(simIsNativeEligible(observation(.authorized, hint: .availableHigh, interactive: true)))
        XCTAssertTrue(simIsNativeEligible(observation(.authorized, hint: .availableLow, interactive: true)))
        XCTAssertFalse(simIsNativeEligible(observation(.authorized, hint: .availableHigh, interactive: false)))
        XCTAssertFalse(simIsNativeEligible(observation(.authorized, hint: .unavailableHigh, interactive: true)))
        XCTAssertFalse(simIsNativeEligible(observation(.authorized, interactive: true)))
        XCTAssertFalse(simIsNativeEligible(observation(.notAuthorized, interactive: true)))
    }

    /// Spec C: an interactive check calls `requestAuthorization` first whatever iOS has cached (it is what matches the
    /// number against the device's plan), so `fresh` always means a live check; a routine one never does.
    func testAnInteractiveCheckAlwaysRequestsAuthorization() {
        for cached in SimAuthorization.allCases {
            XCTAssertTrue(simCheckRequestsAuthorization(interactive: true, cached: cached), "\(cached)")
            XCTAssertFalse(simCheckRequestsAuthorization(interactive: false, cached: cached), "\(cached)")
        }
    }

    /// Spec O: a report's log line carries its status, trigger, seq, `fresh` and iOS's fields.
    func testTheReportLogLineCarriesItsFields() {
        let matched = SimStatusReport(status: .matched, iosAuthStatus: "authorized", iosHint: "available_high", fresh: true, permissionPrompted: true, checkDate: 1_700_000_000)
        XCTAssertEqual(simStatusReportLogDescription(matched, trigger: .permissionResult, seq: 1_700_000_000_123), "status=matched trigger=permission_result seq=1700000000123 fresh=1 prompted=1 ios_auth=authorized ios_hint=available_high check_date=1700000000")
        let noPermission = SimStatusReport(status: .noPermission, iosAuthStatus: "not_determined", iosHint: nil, fresh: false, permissionPrompted: false, checkDate: 5)
        XCTAssertEqual(simStatusReportLogDescription(noPermission, trigger: .daily, seq: 7), "status=no_permission trigger=daily seq=7 fresh=0 prompted=0 ios_auth=not_determined ios_hint=- check_date=5")
        let unsupported = SimStatusReport(status: .unsupported, iosAuthStatus: "not_supported", iosHint: nil, fresh: false, permissionPrompted: false, checkDate: 5)
        XCTAssertTrue(simStatusReportLogDescription(unsupported, trigger: .launch, seq: 8).hasPrefix("status=unsupported trigger=launch seq=8 "))
    }
}

final class SimSequenceTests: XCTestCase {
    func testNextSeqBeforeTheFirstBindIsTheClock() {
        XCTAssertEqual(simBindNextSeq(stored: nil, serverLastSeq: nil, nowMilliseconds: 1_700_000_000_123), 1_700_000_000_123)
    }

    func testNextSeqIncrementsTheStoredValue() {
        XCTAssertEqual(simBindNextSeq(stored: 1_700_000_000_500, serverLastSeq: nil, nowMilliseconds: 1_700_000_000_100), 1_700_000_000_501)
    }

    func testNextSeqAfterAClockRollbackIsStoredPlusOne() {
        XCTAssertEqual(simBindNextSeq(stored: 1_800_000_000_000, serverLastSeq: nil, nowMilliseconds: 1_700_000_000_000), 1_800_000_000_001)
    }

    func testNextSeqWithALostStoreUsesTheServer() {
        XCTAssertEqual(simBindNextSeq(stored: nil, serverLastSeq: 5_000, nowMilliseconds: 4_000), 5_001)
    }

    func testNextSeqTakesTheLargest() {
        XCTAssertEqual(simBindNextSeq(stored: 10, serverLastSeq: 20, nowMilliseconds: 15), 21)
        XCTAssertEqual(simBindNextSeq(stored: 30, serverLastSeq: 20, nowMilliseconds: 15), 31)
        XCTAssertEqual(simBindNextSeq(stored: 10, serverLastSeq: 20, nowMilliseconds: 99), 99)
    }

    func testNextSeqIsAtLeastOne() {
        XCTAssertEqual(simBindNextSeq(stored: nil, serverLastSeq: nil, nowMilliseconds: 0), 1)
        XCTAssertEqual(simBindNextSeq(stored: nil, serverLastSeq: nil, nowMilliseconds: -5), 1)
    }
}

final class SimScheduleTests: XCTestCase {
    func testDueWithoutAValue() {
        XCTAssertEqual(simRoutineDue(nextCheck: nil, now: 100, handledToken: nil), .none)
    }

    func testDueInTheFutureIsATimer() {
        XCTAssertEqual(simRoutineDue(nextCheck: 200, now: 100, handledToken: nil), .at(200))
    }

    func testADueTokenIsHandledOnce() {
        XCTAssertEqual(simRoutineDue(nextCheck: 100, now: 100, handledToken: nil), .now(token: 100))
        XCTAssertEqual(simRoutineDue(nextCheck: 90, now: 100, handledToken: 80), .now(token: 90))
        XCTAssertEqual(simRoutineDue(nextCheck: 90, now: 100, handledToken: 90), .none)
    }

    func testRoles() {
        XCTAssertEqual(simDeviceRole(bound: true, primary: true), .mainDevice)
        XCTAssertEqual(simDeviceRole(bound: true, primary: false), .anotherDevice)
        XCTAssertEqual(simDeviceRole(bound: false, primary: false), .none)
        XCTAssertEqual(simDeviceRole(bound: false, primary: true), .none)
    }

    private func input(_ trigger: SimReportTrigger) -> SimRoutineInput {
        return SimRoutineInput(trigger: trigger, role: .mainDevice, checkerAvailable: true, hasPhoneNumber: true, restricted: false, limited: false, flowRunning: false, reportInFlight: false, stopped: false, floodWaitUntil: nil, lastRoutineReportAt: nil, lastAnswerAt: nil, now: 10_000)
    }

    func testEveryTriggerGoesWhenAllHold() {
        for trigger in [SimReportTrigger.launch, .resume, .daily, .push] {
            XCTAssertTrue(simRoutineReportAllowed(self.input(trigger)), "\(trigger)")
        }
    }

    func testEachConditionStopsEveryTrigger() {
        let blockers: [(inout SimRoutineInput) -> Void] = [
            { $0.role = .anotherDevice },
            { $0.role = .none },
            { $0.checkerAvailable = false },
            { $0.hasPhoneNumber = false },
            { $0.flowRunning = true },
            { $0.reportInFlight = true },
            { $0.stopped = true },
            { $0.floodWaitUntil = 10_001 }
        ]
        for trigger in [SimReportTrigger.launch, .resume, .daily, .push] {
            for (index, block) in blockers.enumerated() {
                var value = self.input(trigger)
                block(&value)
                XCTAssertFalse(simRoutineReportAllowed(value), "\(trigger) blocker \(index)")
            }
        }
    }

    func testAnEndedFloodWaitAllows() {
        var value = self.input(.resume)
        value.floodWaitUntil = 10_000
        XCTAssertTrue(simRoutineReportAllowed(value))
    }

    func testNoRoutineReportWhileRestrictedOrLimited() {
        for trigger in [SimReportTrigger.launch, .resume, .daily] {
            var restricted = self.input(trigger)
            restricted.restricted = true
            XCTAssertFalse(simRoutineReportAllowed(restricted))
            var limited = self.input(trigger)
            limited.limited = true
            XCTAssertFalse(simRoutineReportAllowed(limited))
        }
    }

    func testAPushReportsWhileRestricted() {
        var value = self.input(.push)
        value.restricted = true
        XCTAssertTrue(simRoutineReportAllowed(value))
        value.restricted = false
        value.limited = true
        XCTAssertTrue(simRoutineReportAllowed(value))
    }

    func testAPushWithinAMinuteOfAnAnswerIsSkipped() {
        var value = self.input(.push)
        value.lastAnswerAt = 10_000 - 59
        XCTAssertFalse(simRoutineReportAllowed(value))
        value.lastAnswerAt = 10_000 - 60
        XCTAssertTrue(simRoutineReportAllowed(value))
    }

    func testLaunchWithinTheHourIsSkipped() {
        for trigger in [SimReportTrigger.launch, .resume] {
            var value = self.input(trigger)
            value.lastRoutineReportAt = 10_000 - 3599
            XCTAssertFalse(simRoutineReportAllowed(value))
            value.lastRoutineReportAt = 10_000 - 3600
            XCTAssertTrue(simRoutineReportAllowed(value))
        }
    }

    func testADueTokenIgnoresTheHourFloor() {
        var value = self.input(.daily)
        value.lastRoutineReportAt = 10_000 - 10
        XCTAssertTrue(simRoutineReportAllowed(value))
    }

    func testARoutineFloorInTheFutureAllowsAReport() {
        var value = self.input(.resume)
        value.lastRoutineReportAt = 10_000 + 86_400
        XCTAssertTrue(simRoutineReportAllowed(value))
    }

    func testTriggerStrings() {
        XCTAssertEqual(SimReportTrigger.daily.rawValue, "daily")
        XCTAssertEqual(SimReportTrigger.launch.rawValue, "launch")
        XCTAssertEqual(SimReportTrigger.resume.rawValue, "resume")
        XCTAssertEqual(SimReportTrigger.push.rawValue, "push")
        XCTAssertEqual(SimReportTrigger.bind.rawValue, "bind")
        XCTAssertEqual(SimReportTrigger.recovery.rawValue, "recovery")
        XCTAssertEqual(SimReportTrigger.permissionResult.rawValue, "permission_result")
    }
}

final class SimSwitchesTests: XCTestCase {
    func testSwitchValuesAreTolerant() {
        for value: Any in [true, 1.0, 2, "1", "true", "yes", "TRUE"] {
            XCTAssertTrue(simBindSwitchValue(value), "\(value)")
        }
        for value: Any in [false, 0.0, 0, "", "0", "false", "no", "No", [1]] {
            XCTAssertFalse(simBindSwitchValue(value), "\(value)")
        }
        XCTAssertFalse(simBindSwitchValue(nil))
    }

    func testNativeNeedsTheUI() {
        XCTAssertEqual(SimBindSwitches(enabled: true, native: true, promptInterval: nil), SimBindSwitches(uiEnabled: true, nativeEnabled: true, promptInterval: 86400))
        XCTAssertEqual(SimBindSwitches(enabled: false, native: true, promptInterval: nil), SimBindSwitches(uiEnabled: false, nativeEnabled: false, promptInterval: 86400))
        XCTAssertEqual(SimBindSwitches(enabled: nil, native: nil, promptInterval: nil), SimBindSwitches.off)
        XCTAssertEqual(SimBindSwitches.off, SimBindSwitches(uiEnabled: false, nativeEnabled: false, promptInterval: 86400))
    }

    func testThePromptInterval() {
        XCTAssertEqual(SimBindSwitches(enabled: true, native: nil, promptInterval: 600.0).promptInterval, 600)
        XCTAssertEqual(SimBindSwitches(enabled: true, native: nil, promptInterval: 600.9).promptInterval, 600)
        XCTAssertEqual(SimBindSwitches(enabled: true, native: nil, promptInterval: 3600).promptInterval, 3600)
        XCTAssertEqual(SimBindSwitches(enabled: true, native: nil, promptInterval: "7200").promptInterval, 7200)
        XCTAssertEqual(SimBindSwitches(enabled: true, native: nil, promptInterval: 0.0).promptInterval, 86400)
        XCTAssertEqual(SimBindSwitches(enabled: true, native: nil, promptInterval: -5.0).promptInterval, 86400)
        XCTAssertEqual(SimBindSwitches(enabled: true, native: nil, promptInterval: "soon").promptInterval, 86400)
    }
}

final class SimActionsTests: XCTestCase {
    private func capability(canConfirm: Bool = true, checker: Bool = true, native: Bool = false, nativeUnavailable: Bool = false) -> SimDeviceCapability {
        return SimDeviceCapability(canConfirm: canConfirm, checkerAvailable: checker, nativeEnabled: native, nativeUnavailable: nativeUnavailable)
    }

    private func actions(_ capability: SimDeviceCapability, role: SimDeviceRole, prompt: SimBindPromptKind? = nil, escalated: Bool = false, unavailable: Set<SimBindWay> = [], notInScope: Bool = false, uiEnabled: Bool = true) -> SimVerificationActions {
        return simVerificationActions(SimVerificationInput(capability: capability, uiEnabled: uiEnabled, role: role, prompt: prompt, escalated: escalated, unavailableWays: unavailable, notInScope: notInScope))
    }

    func testCapability() {
        XCTAssertEqual(self.capability(), SimDeviceCapability(canConfirm: true, checkerAvailable: true, nativeEnabled: false, nativeUnavailable: false))
        let full = self.capability(native: true)
        XCTAssertTrue(full.canConfirm)
        XCTAssertTrue(full.canCheck)
        XCTAssertTrue(full.canBindNatively)
        XCTAssertFalse(self.capability(checker: false, native: true).canCheck)
        XCTAssertFalse(self.capability(checker: false, native: true).canBindNatively)
        XCTAssertFalse(self.capability(canConfirm: false, native: true).canCheck)
        XCTAssertFalse(self.capability(native: true, nativeUnavailable: true).canBindNatively)
        XCTAssertTrue(self.capability(native: true, nativeUnavailable: true).canCheck)
    }

    func testPassiveWhenTheDeviceCannotConfirmOrTheUIIsOff() {
        XCTAssertEqual(self.actions(self.capability(canConfirm: false), role: .none), SimVerificationActions(main: .none, otherWays: []))
        XCTAssertEqual(self.actions(self.capability(native: true), role: .mainDevice, uiEnabled: false), SimVerificationActions(main: .none, otherWays: []))
    }

    func testNotInScopeOffersNothing() {
        XCTAssertEqual(self.actions(self.capability(native: true), role: .none, notInScope: true), SimVerificationActions(main: .notNeeded, otherWays: []))
    }

    func testTheMainDeviceAllowsOnAPermissionPrompt() {
        XCTAssertEqual(self.actions(self.capability(), role: .mainDevice, prompt: .permission), SimVerificationActions(main: .allowSimCheck, otherWays: [.sms, .code]))
    }

    func testTheMainDeviceVerifiesNow() {
        XCTAssertEqual(self.actions(self.capability(native: true), role: .mainDevice), SimVerificationActions(main: .verifyNow, otherWays: [.sms, .code]))
        XCTAssertEqual(self.actions(self.capability(), role: .mainDevice, prompt: .warning), SimVerificationActions(main: .verifyNow, otherWays: [.sms, .code]))
        XCTAssertEqual(self.actions(self.capability(), role: .mainDevice, prompt: .bind), SimVerificationActions(main: .verifyNow, otherWays: [.sms, .code]))
    }

    // The server team, 2026-12-20: an already bound main device renews with reportSimStatus, never another
    // confirmSimBindNative (that is for a first binding or a takeover), so its rebind is the SMS, then the code.
    func testEscalatedMainDeviceConfirmsAgainBySmsNeverNatively() {
        XCTAssertEqual(self.actions(self.capability(native: true), role: .mainDevice, prompt: .bind, escalated: true), SimVerificationActions(main: .confirmAgain(.sms), otherWays: [.code]))
        XCTAssertEqual(self.actions(self.capability(), role: .mainDevice, prompt: .bind, escalated: true), SimVerificationActions(main: .confirmAgain(.sms), otherWays: [.code]))
        XCTAssertEqual(self.actions(self.capability(native: true), role: .mainDevice, prompt: .bind, escalated: true, unavailable: [.sms]), SimVerificationActions(main: .confirmAgain(.code), otherWays: []))
    }

    func testAMainDeviceThatCannotCheckSendsAnSms() {
        XCTAssertEqual(self.actions(self.capability(checker: false), role: .mainDevice), SimVerificationActions(main: .confirmSimCard(.sms), otherWays: [.code]))
    }

    func testNoMainDeviceConfirms() {
        XCTAssertEqual(self.actions(self.capability(native: true), role: .none), SimVerificationActions(main: .confirmSimCard(.native), otherWays: [.sms, .code]))
        XCTAssertEqual(self.actions(self.capability(), role: .none), SimVerificationActions(main: .confirmSimCard(.sms), otherWays: [.code]))
        XCTAssertEqual(self.actions(self.capability(native: true, nativeUnavailable: true), role: .none), SimVerificationActions(main: .confirmSimCard(.sms), otherWays: [.code]))
    }

    func testAnotherDeviceMakesThisTheMainDevice() {
        XCTAssertEqual(self.actions(self.capability(native: true), role: .anotherDevice), SimVerificationActions(main: .makeMainDevice(.native), otherWays: [.sms, .code]))
        XCTAssertEqual(self.actions(self.capability(), role: .anotherDevice), SimVerificationActions(main: .makeMainDevice(.sms), otherWays: [.code]))
    }

    func testAnUnavailableSmsLeavesTheCode() {
        XCTAssertEqual(self.actions(self.capability(), role: .none, unavailable: [.sms]), SimVerificationActions(main: .confirmSimCard(.code), otherWays: []))
        XCTAssertEqual(self.actions(self.capability(native: true), role: .none, unavailable: [.sms]), SimVerificationActions(main: .confirmSimCard(.native), otherWays: [.code]))
        XCTAssertEqual(self.actions(self.capability(), role: .mainDevice, unavailable: [.sms]), SimVerificationActions(main: .verifyNow, otherWays: [.code]))
    }

    func testNoWayLeftIsPassive() {
        XCTAssertEqual(self.actions(self.capability(), role: .none, unavailable: [.sms, .code]), SimVerificationActions(main: .none, otherWays: []))
    }

    func testOutcomes() {
        XCTAssertEqual(simBindFlowOutcome(kind: .report, bound: true, primary: true, restricted: false, limited: false, hasPrompt: false), .verified)
        XCTAssertEqual(simBindFlowOutcome(kind: .report, bound: true, primary: true, restricted: true, limited: false, hasPrompt: false), .needsMore)
        XCTAssertEqual(simBindFlowOutcome(kind: .report, bound: true, primary: true, restricted: false, limited: true, hasPrompt: false), .needsMore)
        XCTAssertEqual(simBindFlowOutcome(kind: .report, bound: true, primary: true, restricted: false, limited: false, hasPrompt: true), .needsMore)
        for kind in [SimBindFlowKind.native, .outbound, .code] {
            XCTAssertEqual(simBindFlowOutcome(kind: kind, bound: true, primary: true, restricted: false, limited: false, hasPrompt: false), .thisIsMainDevice)
            XCTAssertEqual(simBindFlowOutcome(kind: kind, bound: true, primary: false, restricted: false, limited: false, hasPrompt: false), .anotherIsMainDevice)
            XCTAssertEqual(simBindFlowOutcome(kind: kind, bound: false, primary: false, restricted: false, limited: false, hasPrompt: false), .needsMore)
        }
    }

    /// A state read apart from the binding call's own answer (a push or probe while polling, the probe after
    /// STORE_FAILED or TOKEN_INVALID) on a device that was already the main one proves nothing by `bound && primary`.
    func testAFormerMainDeviceIsProvenOnlyWithNothingAsked() {
        XCTAssertTrue(simBindStateProvesBinding(wasMainAtStart: false, bound: true, primary: true, restricted: false, limited: false, hasPrompt: false))
        XCTAssertTrue(simBindStateProvesBinding(wasMainAtStart: false, bound: true, primary: true, restricted: true, limited: false, hasPrompt: false))
        XCTAssertFalse(simBindStateProvesBinding(wasMainAtStart: false, bound: true, primary: false, restricted: false, limited: false, hasPrompt: false))
        XCTAssertFalse(simBindStateProvesBinding(wasMainAtStart: false, bound: false, primary: false, restricted: false, limited: false, hasPrompt: false))

        XCTAssertTrue(simBindStateProvesBinding(wasMainAtStart: true, bound: true, primary: true, restricted: false, limited: false, hasPrompt: false))
        XCTAssertFalse(simBindStateProvesBinding(wasMainAtStart: true, bound: true, primary: true, restricted: true, limited: false, hasPrompt: false))
        XCTAssertFalse(simBindStateProvesBinding(wasMainAtStart: true, bound: true, primary: true, restricted: false, limited: true, hasPrompt: false))
        XCTAssertFalse(simBindStateProvesBinding(wasMainAtStart: true, bound: true, primary: true, restricted: false, limited: false, hasPrompt: true))
        XCTAssertFalse(simBindStateProvesBinding(wasMainAtStart: true, bound: true, primary: false, restricted: false, limited: false, hasPrompt: false))
    }

    func testEscalation() {
        XCTAssertTrue(simEscalates(reportMatched: true, outcome: .needsMore))
        XCTAssertFalse(simEscalates(reportMatched: false, outcome: .needsMore))
        XCTAssertFalse(simEscalates(reportMatched: true, outcome: .verified))
    }

    func testActionableLimited() {
        XCTAssertTrue(simLimitedIsActionable(capability: self.capability(), uiEnabled: true, role: .mainDevice))
        XCTAssertTrue(simLimitedIsActionable(capability: self.capability(), uiEnabled: true, role: .none))
        XCTAssertFalse(simLimitedIsActionable(capability: self.capability(), uiEnabled: true, role: .anotherDevice))
        XCTAssertFalse(simLimitedIsActionable(capability: self.capability(), uiEnabled: false, role: .mainDevice))
        XCTAssertFalse(simLimitedIsActionable(capability: self.capability(canConfirm: false), uiEnabled: true, role: .mainDevice))
    }
}

final class SimPromptsTests: XCTestCase {
    private func sheet(prompt: SimBindPromptKind? = .bind, uiEnabled: Bool = true, canConfirm: Bool = true, restricted: Bool = false, surfaceFree: Bool = true, lastShownAt: Int32? = nil, signUp: Bool = false) -> SimBindPromptKind? {
        return simPromptSheet(SimPromptSheetInput(uiEnabled: uiEnabled, canConfirm: canConfirm, prompt: prompt, restricted: restricted, surfaceFree: surfaceFree, lastShownAt: lastShownAt, interval: 86400, now: 1_000_000, signUpRequested: signUp))
    }

    func testTheSheetShowsThePrompt() {
        XCTAssertEqual(self.sheet(prompt: .bind), .bind)
        XCTAssertEqual(self.sheet(prompt: .warning), .warning)
        XCTAssertEqual(self.sheet(prompt: .permission), .permission)
        XCTAssertNil(self.sheet(prompt: nil))
    }

    func testTheSheetNeedsTheUIADeviceAndNoFreeze() {
        XCTAssertNil(self.sheet(uiEnabled: false))
        XCTAssertNil(self.sheet(canConfirm: false))
        XCTAssertNil(self.sheet(restricted: true))
    }

    func testTheSheetWaitsForAFreeSurface() {
        XCTAssertNil(self.sheet(surfaceFree: false))
        XCTAssertNil(self.sheet(surfaceFree: false, signUp: true))
    }

    func testTheSheetShowsOncePerInterval() {
        XCTAssertNil(self.sheet(lastShownAt: 1_000_000 - 86_399))
        XCTAssertEqual(self.sheet(lastShownAt: 1_000_000 - 86_400), .bind)
    }

    func testASheetShownInTheFutureCountsAsElapsed() {
        XCTAssertEqual(self.sheet(lastShownAt: 1_000_000 + 3600), .bind)
    }

    func testSignUpShowsTheBindSheetWithoutAPrompt() {
        XCTAssertEqual(self.sheet(prompt: nil, lastShownAt: 1_000_000 - 10, signUp: true), .bind)
        XCTAssertNil(self.sheet(prompt: nil, uiEnabled: false, signUp: true))
        XCTAssertNil(self.sheet(prompt: nil, canConfirm: false, signUp: true))
    }

    private func notice(prompt: SimBindPromptKind? = .bind, uiEnabled: Bool = true, canConfirm: Bool = true, actionable: Bool = true, restricted: Bool = false, limited: Bool = false, sheetLastShownAt: Int32? = 1, dismissedAt: Int32? = nil) -> SimChatListNotice? {
        return simChatListNotice(SimChatListNoticeInput(uiEnabled: uiEnabled, canConfirm: canConfirm, actionable: actionable, prompt: prompt, restricted: restricted, limited: limited, sheetLastShownAt: sheetLastShownAt, dismissedAt: dismissedAt, interval: 86400, now: 1_000_000))
    }

    func testThePromptNoticeFollowsTheSheet() {
        XCTAssertEqual(self.notice(), .prompt(.bind))
        XCTAssertNil(self.notice(sheetLastShownAt: nil))
        XCTAssertNil(self.notice(prompt: nil))
        XCTAssertNil(self.notice(uiEnabled: false))
        XCTAssertNil(self.notice(canConfirm: false))
        XCTAssertNil(self.notice(restricted: true))
    }

    func testAClosedNoticeReturnsAfterTheInterval() {
        XCTAssertNil(self.notice(dismissedAt: 1_000_000 - 86_399))
        XCTAssertEqual(self.notice(dismissedAt: 1_000_000 - 86_400), .prompt(.bind))
    }

    func testTheLimitedNoticeShowsWithTheUIOff() {
        XCTAssertEqual(self.notice(prompt: nil, uiEnabled: false, canConfirm: false, actionable: false, limited: true, sheetLastShownAt: nil), .limited(actionable: false))
        XCTAssertEqual(self.notice(limited: true), .limited(actionable: true))
        XCTAssertEqual(self.notice(limited: true, dismissedAt: 1_000_000 - 5), .limited(actionable: true))
    }

    func testTheToastPeriod() {
        XCTAssertTrue(simLimitedToastAllowed(lastShownAt: nil, now: 1000))
        XCTAssertFalse(simLimitedToastAllowed(lastShownAt: 1000 - 299, now: 1000))
        XCTAssertTrue(simLimitedToastAllowed(lastShownAt: 1000 - 300, now: 1000))
        XCTAssertTrue(simLimitedToastAllowed(lastShownAt: 2000, now: 1000))
    }

    func testPromptRawValues() {
        XCTAssertEqual(SimBindPromptKind(rawValue: "permission"), .permission)
        XCTAssertEqual(SimBindPromptKind(rawValue: "warning"), .warning)
        XCTAssertEqual(SimBindPromptKind(rawValue: "bind"), .bind)
    }
}

final class SimErrorsTests: XCTestCase {
    func testFloodWait() {
        for flow in [SimBindFlowKind.report, .native, .outbound, .code] {
            XCTAssertEqual(simBindErrorAction(flow: flow, error: "FLOOD_WAIT_42"), .floodWait(seconds: 42))
        }
    }

    func testTheServersErrors() {
        XCTAssertEqual(simBindErrorAction(flow: .native, error: "SIM_BIND_NOT_IN_SCOPE"), .notInScope)
        XCTAssertEqual(simBindErrorAction(flow: .report, error: "SIM_BIND_MOBILE_REQUIRED"), .mobileRequired)
        XCTAssertEqual(simBindErrorAction(flow: .native, error: "SIM_BIND_UNAVAILABLE"), .unavailable)
        XCTAssertEqual(simBindErrorAction(flow: .outbound, error: "SIM_BIND_UNAVAILABLE"), .unavailable)
        XCTAssertEqual(simBindErrorAction(flow: .native, error: "SIM_BIND_NATIVE_REJECTED"), .nativeRejected)
        XCTAssertEqual(simBindErrorAction(flow: .native, error: "SIM_BIND_STRONG_PRIMARY_EXISTS"), .strongPrimaryExists)
        XCTAssertEqual(simBindErrorAction(flow: .code, error: "SIM_BIND_STRONG_PRIMARY_EXISTS"), .strongPrimaryExists)
        XCTAssertEqual(simBindErrorAction(flow: .native, error: "SIM_BIND_STORE_FAILED"), .storeFailed)
        XCTAssertEqual(simBindErrorAction(flow: .outbound, error: "SIM_BIND_SENDER_MISMATCH"), .senderMismatch)
        XCTAssertEqual(simBindErrorAction(flow: .outbound, error: "SIM_BIND_TOKEN_INVALID"), .tokenInvalid)
        XCTAssertEqual(simBindErrorAction(flow: .report, error: "SIM_BIND_STATUS_INVALID"), .statusInvalid)
        XCTAssertEqual(simBindErrorAction(flow: .code, error: "PHONE_CODE_INVALID"), .invalidCode)
        XCTAssertEqual(simBindErrorAction(flow: .code, error: "PHONE_CODE_EMPTY"), .invalidCode)
        XCTAssertEqual(simBindErrorAction(flow: .code, error: "PHONE_CODE_EXPIRED"), .codeExpired)
    }

    func testAnythingElse() {
        XCTAssertEqual(simBindErrorAction(flow: .outbound, error: "INTERNAL"), .keepPolling)
        XCTAssertEqual(simBindErrorAction(flow: .native, error: "INTERNAL"), .failed)
        XCTAssertEqual(simBindErrorAction(flow: .report, error: "INTERNAL"), .failed)
        XCTAssertEqual(simBindErrorAction(flow: .code, error: "INTERNAL"), .failed)
        XCTAssertEqual(simBindErrorAction(flow: .native, error: "FLOOD_WAIT_"), .failed)
    }
}

final class SimPushTests: XCTestCase {
    func testTheVerificationPushUnderBothSpellings() {
        XCTAssertTrue(simBindIsVerificationPush(["loc_key": "VERIFICATION", "custom": ["sim_bind": 1]]))
        XCTAssertTrue(simBindIsVerificationPush(["loc-key": "VERIFICATION", "custom": ["sim_bind": 1]]))
        XCTAssertTrue(simBindIsVerificationPush(["loc_key": "VERIFICATION", "custom": ["sim_bind": "1"]]))
        XCTAssertTrue(simBindIsVerificationPush(["loc-key": "VERIFICATION", "custom": ["sim_bind": 1.0]]))
    }

    func testOtherPushesAreNot() {
        XCTAssertFalse(simBindIsVerificationPush(["loc-key": "MESSAGE_TEXT", "custom": ["sim_bind": 1]]))
        XCTAssertFalse(simBindIsVerificationPush(["loc-key": "VERIFICATION"]))
        XCTAssertFalse(simBindIsVerificationPush(["loc-key": "VERIFICATION", "custom": ["sim_bind": 0]]))
        XCTAssertFalse(simBindIsVerificationPush(["loc-key": "VERIFICATION", "custom": ["sim_bind": "0"]]))
        XCTAssertFalse(simBindIsVerificationPush(["loc-key": "VERIFICATION", "custom": "sim_bind"]))
        XCTAssertFalse(simBindIsVerificationPush([:]))
    }
}
