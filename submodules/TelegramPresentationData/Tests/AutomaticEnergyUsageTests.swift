import Foundation
import XCTest
import TelegramPresentationData

// Automatic power saving goes by the reported battery percentage (UIDevice.batteryLevel rounded) and turns on once it
// is at or below the threshold.
final class AutomaticEnergyUsageTests: XCTestCase {
    func testTurnsOnBelowTheThreshold() {
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.14))
        // 0.144 rounds to 14%.
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.144))
    }

    func testTurnsOnAtTheThreshold() {
        // 0.146, 0.15 and 0.153 all round to 15%.
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.146))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.15))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.153))
    }

    func testStaysOffAboveTheThreshold() {
        // 0.157 rounds to 16%.
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.157))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.16))
    }

    // iOS reports the level in 5% steps (a status bar 43% arrives as 0.45), and the setting's thresholds are 5% steps:
    // a threshold turns on at its own step.
    func testFivePercentSteps() {
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.15))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.1))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.2))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 45, batteryLevel: 0.45))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 45, batteryLevel: 0.5))
    }

    func testEveryWholePercentage() {
        for threshold: Int32 in 5 ... 95 {
            for percentage in 0 ... 100 {
                let level = Float(percentage) / 100.0
                XCTAssertEqual(automaticEnergyUsageShouldBeOn(activationThreshold: threshold, batteryLevel: level), percentage <= Int(threshold), "threshold \(threshold), level \(level)")
            }
        }
    }

    func testUnknownLevelKeepsItOff() {
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: -1.0))
    }

    func testAlwaysOffAndAlwaysOnIgnoreTheLevel() {
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 4, batteryLevel: 0.01))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 96, batteryLevel: 1.0))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 96, batteryLevel: -1.0))
    }

    func testBatteryPercentageRoundsTheReportedLevel() {
        for percentage in 0 ... 100 {
            XCTAssertEqual(batteryPercentage(level: Float(percentage) / 100.0), percentage)
        }
        XCTAssertEqual(batteryPercentage(level: 0.53), 53)
        XCTAssertEqual(batteryPercentage(level: 0.59), 59)
        XCTAssertEqual(batteryPercentage(level: 0.153), 15)
        XCTAssertEqual(batteryPercentage(level: 0.157), 16)
        XCTAssertNil(batteryPercentage(level: -1.0))
    }
}
