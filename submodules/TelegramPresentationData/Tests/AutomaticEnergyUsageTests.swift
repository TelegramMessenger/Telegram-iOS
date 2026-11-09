import Foundation
import XCTest
import TelegramPresentationData

// Automatic power saving goes by the battery percentage iOS shows, which is UIDevice.batteryLevel rounded.
final class AutomaticEnergyUsageTests: XCTestCase {
    func testTurnsOnWhenTheShownPercentageReachesTheThreshold() {
        // 0.153 and 0.146 both show as 15%.
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.153))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.146))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.15))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.14))
    }

    func testStaysOffAboveTheThreshold() {
        // 0.157 shows as 16%.
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.157))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.16))
    }

    // A regression guard: whole-percent levels already compared right before the rounding.
    func testEveryWholePercentage() {
        for threshold: Int32 in 5 ... 95 {
            for percentage in 0 ... 100 {
                let level = Float(percentage) / 100.0
                XCTAssertEqual(automaticEnergyUsageShouldBeOn(activationThreshold: threshold, batteryLevel: level), percentage <= Int(threshold), "threshold \(threshold), level \(level)")
            }
        }
    }

    func testFivePercentQuantisedLevels() {
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.2))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.15))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 17, batteryLevel: 0.15))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 17, batteryLevel: 0.2))
    }

    func testUnknownLevelKeepsItOff() {
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: -1.0))
    }

    func testAlwaysOffAndAlwaysOnIgnoreTheLevel() {
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 4, batteryLevel: 0.01))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 96, batteryLevel: 1.0))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 96, batteryLevel: -1.0))
    }

    func testBatteryPercentageMatchesTheShownOne() {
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
