import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The Lean sync core's server-controlled key (`ios_lean_sync_core`, the M2b plan's decision 8) and the Debug Settings
/// override over it: what `accountWithId` and the notification extension's `standaloneStateManager` resolve. The key is
/// the account's (its app configuration); the override is the app's (`LeanSyncCoreSettings` in the account manager).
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

    /// The override's true and false win over the key, in every build; nil follows it.
    func testTheOverrideWins() {
        let on = self.configuration(true)
        let off = self.configuration(false)
        func resolve(_ configuration: AppConfiguration, _ override: Bool?) -> Bool {
            return resolveUseLeanSyncCore(appConfiguration: configuration, settings: LeanSyncCoreSettings(useLeanSyncCore: override))
        }
        XCTAssertTrue(resolve(off, true))
        XCTAssertTrue(resolve(self.configuration(nil), true))
        XCTAssertFalse(resolve(on, false))
        XCTAssertTrue(resolve(on, nil))
        XCTAssertFalse(resolve(off, nil))
        XCTAssertTrue(resolveUseLeanSyncCore(appConfiguration: on, settings: nil))
    }

    /// The switch as an opening account reads it: the override from an account manager transaction, then the key from the
    /// account's (`accountWithId` and `standaloneStateManager` both do this).
    private func stored(_ fixture: StateSyncFixture) -> Bool? {
        let settings = fixture.wait(fixture.accountManager.transaction { transaction -> LeanSyncCoreSettings? in
            return leanSyncCoreSettings(transaction: transaction)
        }) ?? nil
        return fixture.transaction { transaction -> Bool in
            return storedUseLeanSyncCore(transaction: transaction, settings: settings)
        }
    }

    private func setOverride(_ fixture: StateSyncFixture, _ value: Bool?) {
        let _ = fixture.wait(updateLeanSyncCoreSettings(accountManager: fixture.accountManager, { settings in
            var settings = settings
            settings.useLeanSyncCore = value
            return settings
        }))
    }

    /// The app and the notification extension read the same stored configuration through one function
    /// (`storedUseLeanSyncCore`): the key stored for the account turns both on, and the override wins.
    func testTheExtensionResolvesAsTheAppDoes() throws {
        let fixture = try StateSyncFixture(name: "lean-key")
        defer {
            let _ = fixture.close()
        }
        XCTAssertEqual(self.stored(fixture), false)
        fixture.seedAppConfiguration(["ios_lean_sync_core": true])
        XCTAssertEqual(self.stored(fixture), true)
        self.setOverride(fixture, false)
        XCTAssertEqual(self.stored(fixture), false)
        self.setOverride(fixture, nil)
        XCTAssertEqual(self.stored(fixture), true)
    }

    /// The override is the app's, as the network engine's switch is: it lives in the account manager's shared data, so
    /// an account database that holds nothing (a new account, or one after Debug Settings ▸ Clear Database) opens on it,
    /// and setting it writes nothing into the account's database.
    func testTheOverrideIsTheAppsNotTheAccounts() throws {
        let fixture = try StateSyncFixture(name: "lean-override-app")
        defer {
            let _ = fixture.close()
        }
        XCTAssertEqual(self.stored(fixture), false)
        self.setOverride(fixture, true)
        XCTAssertEqual(self.stored(fixture), true)
        XCTAssertEqual(fixture.wait(fixture.accountManager.transaction { transaction -> Bool? in
            return transaction.getSharedData(SharedDataKeys.leanSyncCoreSettings)?.get(LeanSyncCoreSettings.self)?.useLeanSyncCore
        }) ?? nil, true)
        XCTAssertNil(fixture.transaction { transaction -> PreferencesEntry? in
            return transaction.getPreferencesEntry(key: PreferencesKeys.stateSyncDebugSettings)
        } ?? nil)
        self.setOverride(fixture, nil)
        XCTAssertEqual(self.stored(fixture), false)
    }
}
