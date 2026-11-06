import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The Lean sync core's server-controlled key (`ios_lean_sync_core`, the M2b plan's decision 8) and the Debug Settings
/// override over it: what `accountWithId` and the notification extension's `standaloneStateManager` resolve.
final class LeanSyncCoreKeyTests: XCTestCase {
    private func configuration(_ value: Any?) -> AppConfiguration {
        var dictionary: [String: Any] = ["other_key": 1]
        if let value {
            dictionary["ios_lean_sync_core"] = value
        }
        return AppConfiguration(data: JSON(dictionary: dictionary), hash: 1)
    }

    func testAnAbsentKeyIsOff() {
        XCTAssertFalse(leanSyncCoreKeyEnabled(appConfiguration: self.configuration(nil)))
        XCTAssertFalse(leanSyncCoreKeyEnabled(appConfiguration: .defaultValue))
    }

    func testTrueValuesTurnItOn() {
        for value: Any in [true, 1, 1.0, "true", "1", "yes"] {
            XCTAssertTrue(leanSyncCoreKeyEnabled(appConfiguration: self.configuration(value)), "\(value)")
        }
    }

    func testFalseValuesKeepItOff() {
        for value: Any in [false, 0, 0.0, "false", "0", "", "no", NSNull()] {
            XCTAssertFalse(leanSyncCoreKeyEnabled(appConfiguration: self.configuration(value)), "\(value)")
        }
    }

    /// The key turns a path on, so a value it does not recognise keeps it off (the M2b review's M3; a kill switch's
    /// parse, which it copied, turned these on).
    func testUnrecognisedValuesKeepItOff() {
        for value: Any in ["maybe", "on", [1], ["enabled": true]] {
            XCTAssertFalse(leanSyncCoreKeyEnabled(appConfiguration: self.configuration(value)), "\(value)")
        }
    }

    /// In DEBUG builds the override's true and false win over the key; nil follows it.
    func testTheOverrideWinsWhereItCounts() {
        let on = self.configuration(true)
        let off = self.configuration(false)
        func resolve(_ configuration: AppConfiguration, _ override: Bool?) -> Bool {
            return resolveUseLeanSyncCore(appConfiguration: configuration, debugSettings: StateSyncDebugSettings(ptsTotalLimitOverride: nil, useLeanSyncCore: override), honorsDebugOverride: true)
        }
        XCTAssertTrue(resolve(off, true))
        XCTAssertFalse(resolve(on, false))
        XCTAssertTrue(resolve(on, nil))
        XCTAssertFalse(resolve(off, nil))
        XCTAssertTrue(resolveUseLeanSyncCore(appConfiguration: on, debugSettings: nil, honorsDebugOverride: true))
    }

    /// A release build ignores the override: the key decides.
    func testAReleaseBuildFollowsTheKeyOnly() {
        func resolve(_ configuration: AppConfiguration, _ override: Bool?) -> Bool {
            return resolveUseLeanSyncCore(appConfiguration: configuration, debugSettings: StateSyncDebugSettings(ptsTotalLimitOverride: nil, useLeanSyncCore: override), honorsDebugOverride: false)
        }
        XCTAssertTrue(resolve(self.configuration(true), false))
        XCTAssertFalse(resolve(self.configuration(false), true))
        XCTAssertFalse(resolve(self.configuration(nil), true))
    }

    /// The app and the notification extension read the same stored configuration through one function
    /// (`storedUseLeanSyncCore`): the key stored for the account turns both on, and the override (in DEBUG) wins.
    func testTheExtensionResolvesAsTheAppDoes() throws {
        let fixture = try StateSyncFixture(name: "lean-key")
        defer {
            let _ = fixture.close()
        }
        let original = LeanSyncCoreSwitch.honorsDebugOverride
        defer {
            LeanSyncCoreSwitch.honorsDebugOverride = original
        }
        LeanSyncCoreSwitch.honorsDebugOverride = true
        XCTAssertEqual(fixture.transaction { storedUseLeanSyncCore(transaction: $0) }, false)
        fixture.seedAppConfiguration(["ios_lean_sync_core": true])
        XCTAssertEqual(fixture.transaction { storedUseLeanSyncCore(transaction: $0) }, true)
        fixture.seedStateSyncDebugSettings(StateSyncDebugSettings(ptsTotalLimitOverride: nil, useLeanSyncCore: false))
        XCTAssertEqual(fixture.transaction { storedUseLeanSyncCore(transaction: $0) }, false)
        LeanSyncCoreSwitch.honorsDebugOverride = false
        XCTAssertEqual(fixture.transaction { storedUseLeanSyncCore(transaction: $0) }, true)
    }
}
