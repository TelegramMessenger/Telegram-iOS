import XCTest
import TelegramUIPreferences
@testable import SettingsUI

/// Data and Storage offers cellular auto-download settings only on a device that has a cellular modem: every iPhone,
/// and an iPad (or anything else) that has a cellular data interface, SIM or not. A Wi-Fi-only iPad has none.
final class CellularCapabilityTests: XCTestCase {
    private let wifiOnlyInterfaces = ["lo0", "en0", "en1", "awdl0", "llw0", "utun0", "anpi0", "ap1"]
    private let cellularInterfaces = ["lo0", "pdp_ip0", "pdp_ip1", "pdp_ip2", "en0", "en2", "awdl0", "utun0"]

    func testEveryIPhoneHasCellular() {
        XCTAssertTrue(deviceHasCellularCapability(modelCode: "iPhone18,1", interfaceNames: self.cellularInterfaces))
        // Whatever state the modem's interfaces are in (no SIM, airplane mode), an iPhone has one.
        XCTAssertTrue(deviceHasCellularCapability(modelCode: "iPhone18,1", interfaceNames: self.wifiOnlyInterfaces))
        XCTAssertTrue(deviceHasCellularCapability(modelCode: "iPhone18,1", interfaceNames: []))
    }

    func testCellularIPadHasCellular() {
        XCTAssertTrue(deviceHasCellularCapability(modelCode: "iPad16,4", interfaceNames: self.cellularInterfaces))
        XCTAssertTrue(deviceHasCellularCapability(modelCode: "iPad99,9", interfaceNames: ["en0", "pdp_ip0"]))
    }

    func testWifiOnlyDevicesHaveNoCellular() {
        XCTAssertFalse(deviceHasCellularCapability(modelCode: "iPad16,3", interfaceNames: self.wifiOnlyInterfaces))
        XCTAssertFalse(deviceHasCellularCapability(modelCode: "iPod9,1", interfaceNames: self.wifiOnlyInterfaces))
        // An iOS app on a Mac, or a simulator whose simulated model is unknown.
        XCTAssertFalse(deviceHasCellularCapability(modelCode: "arm64", interfaceNames: self.wifiOnlyInterfaces))
        XCTAssertFalse(deviceHasCellularCapability(modelCode: "", interfaceNames: []))
    }

    func testSimulatorTakesTheSimulatedModel() {
        XCTAssertEqual(cellularCapabilityModelCode(machine: "arm64", simulatorModelIdentifier: "iPhone18,1"), "iPhone18,1")
        XCTAssertEqual(cellularCapabilityModelCode(machine: "arm64", simulatorModelIdentifier: "iPad16,3"), "iPad16,3")
        XCTAssertEqual(cellularCapabilityModelCode(machine: "iPad16,4", simulatorModelIdentifier: nil), "iPad16,4")
        XCTAssertEqual(cellularCapabilityModelCode(machine: "arm64", simulatorModelIdentifier: ""), "arm64")
    }

    func testIPhoneSimulatorHasCellular() {
        // The test runner is an iPhone simulator: the real interface walk and the simulated model together.
        XCTAssertTrue(currentDeviceHasCellularCapability())
    }

    func testAutomaticDownloadRowsWithCellular() {
        XCTAssertEqual(automaticDownloadConnectionTypes(hasCellular: true), [.cellular, .wifi])
    }

    func testAutomaticDownloadRowsWithoutCellular() {
        XCTAssertEqual(automaticDownloadConnectionTypes(hasCellular: false), [.wifi])
    }

    func testResetIsOffForDefaultSettings() {
        let settings = MediaAutoDownloadSettings.defaultSettings
        XCTAssertFalse(isAutomaticDownloadResetEnabled(settings: settings, hasCellular: true))
        XCTAssertFalse(isAutomaticDownloadResetEnabled(settings: settings, hasCellular: false))
    }

    func testResetFollowsWifiChanges() {
        var settings = MediaAutoDownloadSettings.defaultSettings
        settings.wifi.enabled = false
        XCTAssertTrue(isAutomaticDownloadResetEnabled(settings: settings, hasCellular: true))
        XCTAssertTrue(isAutomaticDownloadResetEnabled(settings: settings, hasCellular: false))
    }

    func testResetFollowsCellularChangesOnlyWhenTheRowShows() {
        var settings = MediaAutoDownloadSettings.defaultSettings
        settings.cellular.enabled = false
        XCTAssertTrue(isAutomaticDownloadResetEnabled(settings: settings, hasCellular: true))
        // Nothing on screen differs from the defaults, so there is nothing to reset.
        XCTAssertFalse(isAutomaticDownloadResetEnabled(settings: settings, hasCellular: false))
    }
}
