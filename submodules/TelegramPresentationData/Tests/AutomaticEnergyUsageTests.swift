import Foundation
import XCTest
import TelegramPresentationData

// Automatic power saving goes by the reported battery percentage (UIDevice.batteryLevel rounded) and, as the
// setting's "When Below N%" says, turns on when it is below N.
final class AutomaticEnergyUsageTests: XCTestCase {
    func testTurnsOnBelowTheThreshold() {
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.14))
        // 0.144 rounds to 14%.
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.144))
    }

    func testStaysOffAtTheThreshold() {
        // 0.146, 0.15 and 0.153 all round to 15%, which is not below 15%.
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.146))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.15))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.153))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 16, batteryLevel: 0.153))
    }

    func testStaysOffAboveTheThreshold() {
        // 0.157 rounds to 16%.
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.157))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.16))
    }

    // #202, when iOS reports the status bar's 43% exactly: "When Below 44%" turns it on, "When Below 43%" does not.
    // The reporter's iOS 17+ device reports it as 0.45 instead: testFivePercentQuantisedLevels.
    func testShownFortyThreePercentWithAThresholdOfFortyFour() {
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 44, batteryLevel: 0.43))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 43, batteryLevel: 0.43))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 44, batteryLevel: 0.42))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 44, batteryLevel: 0.41))
    }

    // iOS 17+ rounds UIDevice.batteryLevel to 5% steps, so a status bar 43% arrives as 0.45: the decision can only go
    // by that.
    func testFivePercentQuantisedLevels() {
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 44, batteryLevel: 0.45))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 45, batteryLevel: 0.45))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 46, batteryLevel: 0.45))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.15))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 15, batteryLevel: 0.1))
        XCTAssertTrue(automaticEnergyUsageShouldBeOn(activationThreshold: 17, batteryLevel: 0.15))
        XCTAssertFalse(automaticEnergyUsageShouldBeOn(activationThreshold: 17, batteryLevel: 0.2))
    }

    func testEveryWholePercentage() {
        for threshold: Int32 in 5 ... 95 {
            for percentage in 0 ... 100 {
                let level = Float(percentage) / 100.0
                XCTAssertEqual(automaticEnergyUsageShouldBeOn(activationThreshold: threshold, batteryLevel: level), percentage < Int(threshold), "threshold \(threshold), level \(level)")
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
