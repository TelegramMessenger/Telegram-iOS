import Foundation
import XCTest
@testable import TelegramVoip

// When a 1:1 call may send AV1 by the device's power state: off at once in Low Power Mode, below 20% battery or at a
// serious/critical thermal state; back only with all three clear, battery at 25% or more (or unknown), and 30 s after
// the switch away.
final class Av1SendPowerPolicyTests: XCTestCase {
    private func state(lowPower: Bool = false, battery: Float = 0.8, thermal: ProcessInfo.ThermalState = .nominal) -> Av1SendPowerState {
        return Av1SendPowerState(isLowPowerModeEnabled: lowPower, batteryLevel: battery, thermalState: thermal)
    }

    func testStartsAllowed() {
        let policy = Av1SendPowerPolicy()
        XCTAssertTrue(policy.isAv1Allowed)
    }

    func testLowPowerModeDisallows() {
        var policy = Av1SendPowerPolicy()
        XCTAssertFalse(policy.update(state: state(lowPower: true), now: 0.0))
        XCTAssertFalse(policy.isAv1Allowed)
    }

    func testBatteryBelow20Disallows() {
        var policy = Av1SendPowerPolicy()
        XCTAssertTrue(policy.update(state: state(battery: 0.20), now: 0.0))
        XCTAssertFalse(policy.update(state: state(battery: 0.19), now: 1.0))
    }

    func testBatteryReturnsAt25NotBefore() {
        var policy = Av1SendPowerPolicy()
        XCTAssertFalse(policy.update(state: state(battery: 0.15), now: 0.0))
        XCTAssertFalse(policy.update(state: state(battery: 0.24), now: 40.0))
        XCTAssertTrue(policy.update(state: state(battery: 0.25), now: 41.0))
    }

    func testSeriousAndCriticalDisallow() {
        for thermal: ProcessInfo.ThermalState in [.serious, .critical] {
            var policy = Av1SendPowerPolicy()
            XCTAssertFalse(policy.update(state: state(thermal: thermal), now: 0.0))
        }
    }

    func testFairKeepsAllowed() {
        var policy = Av1SendPowerPolicy()
        XCTAssertTrue(policy.update(state: state(thermal: .fair), now: 0.0))
    }

    func testFairAllowsReturning() {
        var policy = Av1SendPowerPolicy()
        XCTAssertFalse(policy.update(state: state(thermal: .serious), now: 0.0))
        XCTAssertTrue(policy.update(state: state(thermal: .fair), now: 30.0))
    }

    func testDwell30SecondsBeforeReturning() {
        var policy = Av1SendPowerPolicy()
        XCTAssertFalse(policy.update(state: state(lowPower: true), now: 0.0))
        XCTAssertFalse(policy.update(state: state(), now: 10.0))
        XCTAssertFalse(policy.update(state: state(), now: 29.9))
        XCTAssertTrue(policy.update(state: state(), now: 30.0))
    }

    // The dwell counts from the switch away, not from when the condition last held.
    func testDwellCountsFromTheSwitchAway() {
        var policy = Av1SendPowerPolicy()
        XCTAssertFalse(policy.update(state: state(lowPower: true), now: 0.0))
        XCTAssertFalse(policy.update(state: state(lowPower: true), now: 20.0))
        XCTAssertTrue(policy.update(state: state(), now: 30.0))
    }

    func testUnknownBatteryIsFine() {
        var policy = Av1SendPowerPolicy()
        XCTAssertTrue(policy.update(state: state(battery: -1.0), now: 0.0))
        XCTAssertFalse(policy.update(state: state(lowPower: true), now: 1.0))
        XCTAssertTrue(policy.update(state: state(battery: -1.0), now: 31.0))
    }
}
