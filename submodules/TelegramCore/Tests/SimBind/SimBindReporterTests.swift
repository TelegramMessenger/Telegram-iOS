import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding (India), Part 3: routine reports (`SimBindReporter`, spec D) and the probes added with the UI on
/// (spec E).
final class SimBindReporterTests: SimBindContextTestCase {

    func testALaunchReportOnTheMainDevice() {
        self.saveState(flags: Self.mainDevice)
        self.makeContext()

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "no launch report")
        guard let status = self.reportedStatus() else {
            return
        }
        XCTAssertEqual(status.trigger, "launch")
        if case .simMatchStatusMatched = status.status {
        } else {
            XCTFail("status \(status.status)")
        }
        XCTAssertEqual(status.flags & (1 << 0), 0, "a cached check reported as fresh")
        XCTAssertEqual(status.flags & (1 << 8), 0, "a cached check reported permission_prompted")
        XCTAssertEqual(status.iosAuthStatus, "authorized")
        XCTAssertEqual(status.iosHint, "available_high")
        XCTAssertGreaterThanOrEqual(status.seq, 1)
        XCTAssertEqual(self.lineage()?.lastSeq, status.seq)
        XCTAssertEqual(self.checker.calls, [false])
        XCTAssertEqual(self.count(Self.getSimBindState), 0, "the switch-on probe went beside the launch report")
    }

    /// The server's note of 2026-12-20: routine reports do not depend on the binding UI (`sim_bind_enabled`); the probes
    /// the UI adds still do.
    func testALaunchReportWithTheUIOff() {
        self.setSwitches(enabled: false)
        self.saveState(flags: Self.mainDevice)
        self.makeContext()

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "no launch report with the UI off")
        XCTAssertEqual(self.reportedStatus()?.trigger, "launch")
        XCTAssertEqual(self.count(Self.getSimBindState), 0, "a probe with the UI off")
    }

    func testADueTokenReportsWithTheUIOff() {
        self.setSwitches(enabled: false)
        let token = self.nowSeconds - 10
        self.saveState(flags: Self.mainDevice, nextCheck: token)
        self.makeContext()

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "a due next_check did not report with the UI off")
        XCTAssertEqual(self.reportedStatus()?.trigger, "daily")
    }

    func testAResumeAfterTheHourReportsWithTheUIOff() {
        self.setSwitches(enabled: false)
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.fixture.eventually {
            return self.lineage()?.lastRoutineReportAt != nil
        }

        foreground.set(false)
        self.advance(3700)
        foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus, count: 2), "a resume did not report with the UI off")
        XCTAssertEqual(self.reportedStatus(1)?.trigger, "resume")
    }

    func testAPushReportsWithTheUIOff() {
        self.setSwitches(enabled: false)
        self.saveState(flags: Self.mainDevice | Self.restrictedBit)
        self.makeContext()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit))))
        guard let context = self.context else {
            XCTFail()
            return
        }

        self.disposables.append(context.reportForPush().start())

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "the push did not report with the UI off")
        XCTAssertEqual(self.reportedStatus()?.trigger, "push")
    }

    /// Not a report's condition: the UI's own probes (the switch's and a stale state's) stay off with it.
    func testNoUIProbesWithTheUIOff() {
        self.setSwitches(enabled: false)
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.boundBit | Self.requiredBit)
        self.makeContext(foreground: foreground.get())
        self.assertNone(Self.getSimBindState, "a switch-on probe with the UI off")

        foreground.set(false)
        self.advance(3700)
        foreground.set(true)

        self.assertNone(Self.getSimBindState, "a stale-state probe with the UI off")
        self.assertNone(Self.reportSimStatus, "a report on another device")
    }

    func testNoReportOnAnotherDevice() {
        self.saveState(flags: Self.boundBit | Self.requiredBit)
        self.makeContext()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "no switch-on probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.boundBit | Self.requiredBit))))

        self.assertNone(Self.reportSimStatus, "a report on another device")
    }

    func testNoReportWithoutAChecker() {
        setSimStatusChecker(nil)
        self.saveState(flags: Self.mainDevice)
        self.makeContext()

        self.assertNone(Self.reportSimStatus, "a report without a checker")
    }

    func testNoReportWithoutAPhoneNumber() {
        self.seedAccountUser(phone: nil)
        self.saveState(flags: Self.mainDevice)
        self.makeContext()

        self.assertNone(Self.reportSimStatus, "a report without a phone number")
    }

    func testNoRoutineReportWhileRestricted() {
        self.saveState(flags: Self.mainDevice | Self.restrictedBit)
        self.makeContext()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit))))

        self.assertNone(Self.reportSimStatus, "a routine report while restricted")
    }

    func testACheckErrorAllocatesAndSendsNothing() {
        self.checker.observation = SimCheckObservation(authorization: nil, authorizationBefore: nil, hint: nil, interactive: false, checkDate: 0)
        self.saveState(flags: Self.mainDevice)
        self.makeContext()

        self.fixture.eventually {
            return self.checker.calls.count == 1
        }
        self.assertNone(Self.reportSimStatus, "a check error was reported")
        XCTAssertNil(self.lineage()?.lastSeq, "a check error allocated a seq")
    }

    func testAResumeWithinTheHourSendsNothing() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.fixture.eventually {
            return self.lineage()?.lastRoutineReportAt != nil
        }

        foreground.set(false)
        self.advance(600)
        foreground.set(true)

        self.assertNone(Self.reportSimStatus, beyond: 1, "a resume within the hour reported")
    }

    func testAResumeAfterTheHourReports() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice))))
        self.fixture.eventually {
            return self.lineage()?.lastRoutineReportAt != nil
        }

        foreground.set(false)
        self.advance(3700)
        foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus, count: 2), "a resume after the hour did not report")
        XCTAssertEqual(self.reportedStatus(1)?.trigger, "resume")
        XCTAssertGreaterThan(self.reportedStatus(1)?.seq ?? 0, self.reportedStatus(0)?.seq ?? 0)
    }

    func testADueTokenReportsOnceAsDaily() {
        let token = self.nowSeconds - 10
        self.saveState(flags: Self.mainDevice, nextCheck: token)
        self.makeContext()

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertEqual(self.reportedStatus()?.trigger, "daily")
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice, nextCheck: token))))
        self.fixture.eventually {
            return self.lineage()?.handledDueToken == token
        }
        XCTAssertNotNil(self.lineage()?.lastRoutineReportAt)

        self.server.push(self.stateUpdates(flags: Self.mainDevice, nextCheck: token))
        self.assertNone(Self.reportSimStatus, beyond: 1, "a handled due token reported again")
    }

    func testAFutureNextCheckReportsWhenItComes() {
        let lastReport = self.nowSeconds
        let _ = self.fixture.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindLineage, value: PreferencesEntry(SavedSimBindLineage(lastRoutineReportAt: lastReport)))
        }
        self.saveState(flags: Self.mainDevice, nextCheck: self.nowSeconds + 1)
        self.makeContext()
        // Within the hour of the last report: no launch report, so the switch-on probe goes.
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice, nextCheck: self.nowSeconds + 1))))
        self.assertNone(Self.reportSimStatus, within: 0.3, "a report before next_check")

        self.advance(5)

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "next_check came and nothing reported")
        XCTAssertEqual(self.reportedStatus()?.trigger, "daily")
    }

    func testAPushReportsWhileRestrictedAndCompletes() {
        self.saveState(flags: Self.mainDevice | Self.restrictedBit)
        self.makeContext()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit))))
        guard let context = self.context else {
            XCTFail()
            return
        }

        let completed = Atomic<Bool>(value: false)
        self.disposables.append(context.reportForPush().start(completed: {
            let _ = completed.swap(true)
        }))

        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus), "the push did not report")
        XCTAssertEqual(self.reportedStatus()?.trigger, "push")
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertFalse(completed.with { $0 }, "the push report completed before its answer")
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit))))
        self.fixture.eventually {
            return completed.with { $0 }
        }
    }

    func testAPushWithoutAnAnswerCompletesAfterItsWait() {
        self.saveState(flags: Self.mainDevice | Self.restrictedBit)
        self.makeContext(timings: SimBindTimings(pushWait: 0.5))
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.mainDevice | Self.restrictedBit))))
        guard let context = self.context else {
            XCTFail()
            return
        }

        let completed = Atomic<Bool>(value: false)
        self.disposables.append(context.reportForPush().start(completed: {
            let _ = completed.swap(true)
        }))
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        self.fixture.eventually {
            return completed.with { $0 }
        }
    }

    func testOneReportInFlight() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))

        foreground.set(false)
        self.advance(3700)
        foreground.set(true)

        self.assertNone(Self.reportSimStatus, beyond: 1, "a second report while one is in flight")
        XCTAssertEqual(self.checker.calls.count, 1)
    }

    func testAFloodWaitPausesRoutineReports() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .error(code: 420, text: "FLOOD_WAIT_30")))
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.2)

        foreground.set(false)
        self.advance(10)
        foreground.set(true)
        self.assertNone(Self.reportSimStatus, beyond: 1, "a report during the flood wait")

        foreground.set(false)
        self.advance(21)
        foreground.set(true)
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus, count: 2), "no report after the flood wait")
    }

    func testNotInScopeStopsReportsForTheProcess() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.mainDevice)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .error(code: 400, text: "SIM_BIND_NOT_IN_SCOPE")))
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.2)

        foreground.set(false)
        self.advance(7200)
        foreground.set(true)

        self.assertNone(Self.reportSimStatus, beyond: 1, "a report after NOT_IN_SCOPE")
    }

    func testTheAnswersStateIsApplied() {
        self.saveState(flags: Self.mainDevice)
        self.makeContext()
        XCTAssertTrue(self.server.waitForRequest(Self.reportSimStatus))
        XCTAssertTrue(self.server.release(Self.reportSimStatus, with: .result(self.stateUpdates(flags: Self.mainDevice, prompt: .simBindPromptBind))))

        self.fixture.eventually {
            return self.savedState()?.prompt == .bind
        }
    }

    func testTheSwitchOnProbesOnce() {
        self.setSwitches(enabled: false)
        self.saveState(flags: Self.boundBit | Self.requiredBit)
        self.makeContext()
        self.assertNone(Self.getSimBindState, "a probe with the UI off")

        self.setSwitches(enabled: true)
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "turning the switch on did not probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.boundBit | Self.requiredBit))))

        self.setSwitches(enabled: false)
        self.setSwitches(enabled: true)
        self.assertNone(Self.getSimBindState, beyond: 1, "the switch probed twice in one process")
    }

    func testAStaleStateProbesOnForeground() {
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        self.saveState(flags: Self.boundBit | Self.requiredBit)
        self.makeContext(foreground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.stateUpdates(flags: Self.boundBit | Self.requiredBit))))
        self.server.flush()

        foreground.set(false)
        self.advance(600)
        foreground.set(true)
        self.assertNone(Self.getSimBindState, beyond: 1, "a fresh state was asked for again")

        foreground.set(false)
        self.advance(3700)
        foreground.set(true)
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "a stale state was not asked for")
    }

    func testMakeInputSimStatusSetsTheFlags() {
        let report = SimStatusReport(status: .noPermission, iosAuthStatus: "not_determined", iosHint: nil, fresh: true, permissionPrompted: true, checkDate: 77)
        switch makeInputSimStatus(report, trigger: .permissionResult, seq: 42) {
        case let .inputSimStatus(data):
            XCTAssertEqual(data.flags, (1 << 0) | (1 << 6) | (1 << 8))
            XCTAssertEqual(data.trigger, "permission_result")
            XCTAssertEqual(data.seq, 42)
            XCTAssertEqual(data.checkDate, 77)
            XCTAssertEqual(data.iosAuthStatus, "not_determined")
            XCTAssertNil(data.iosHint)
            XCTAssertNil(data.matchedSubscriptionId)
            XCTAssertNil(data.slots)
            XCTAssertNil(data.env)
            if case .simMatchStatusNoPermission = data.status {
            } else {
                XCTFail("status \(data.status)")
            }
        }
        let matched = SimStatusReport(status: .matched, iosAuthStatus: "authorized", iosHint: "available_low", fresh: false, permissionPrompted: false, checkDate: 1)
        switch makeInputSimStatus(matched, trigger: .daily, seq: 1) {
        case let .inputSimStatus(data):
            XCTAssertEqual(data.flags, (1 << 6) | (1 << 7))
            XCTAssertEqual(data.iosHint, "available_low")
        }
    }
}
