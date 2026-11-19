import XCTest
@testable import SettingsUI

/// The Power Saving threshold slider's positions: off, 5% to 95% in 5% steps, always.
final class EnergyUsageBatteryLevelSliderTests: XCTestCase {
    func testEveryPositionIsAFivePercentStepBetweenOffAndAlways() {
        XCTAssertEqual(energyUsageBatteryLevelSliderPositionCount, 21)
        XCTAssertEqual(energyUsageBatteryLevelThreshold(sliderPosition: 0), 4)
        for position in 1 ..< energyUsageBatteryLevelSliderPositionCount - 1 {
            XCTAssertEqual(energyUsageBatteryLevelThreshold(sliderPosition: position), Int32(position * 5))
        }
        XCTAssertEqual(energyUsageBatteryLevelThreshold(sliderPosition: energyUsageBatteryLevelSliderPositionCount - 1), 96)
    }

    func testAThresholdShowsAtItsOwnPosition() {
        for position in 0 ..< energyUsageBatteryLevelSliderPositionCount {
            XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: energyUsageBatteryLevelThreshold(sliderPosition: position)), position)
        }
        // The default.
        XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: 15), 3)
    }

    func testAThresholdBetweenStepsShowsAtTheNearestStep() {
        XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: 44), 9)
        XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: 42), 8)
        // Never on off or always.
        XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: 5), 1)
        XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: 6), 1)
        XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: 95), 19)
        XCTAssertEqual(energyUsageBatteryLevelSliderPosition(threshold: 94), 19)
    }
}
