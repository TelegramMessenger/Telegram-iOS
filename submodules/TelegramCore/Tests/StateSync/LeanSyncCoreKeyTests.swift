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

    /// Each path's name, as the manager's start-up log line and the launch timeline's `path=` give it (the one machine's
    /// minor M6: values 1 and 2 logged alike, the debug launch line only whether the core was on); the launch A/B's
    /// scripts read these names.
    func testEachPathHasItsLogName() {
        XCTAssertEqual(LeanSyncCoreVariant.old.pathName, "old")
        XCTAssertEqual(LeanSyncCoreVariant.core.pathName, "core")
        XCTAssertEqual(LeanSyncCoreVariant.oneMachine.pathName, "one")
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
            return resolveUseLeanSyncCore(appConfiguration: configuration, settings: LeanSyncCoreSettings(useLeanSyncCore: override), lastServerKey: nil)
        }
        XCTAssertTrue(resolve(off, true))
        XCTAssertTrue(resolve(self.configuration(nil), true))
        XCTAssertFalse(resolve(on, false))
        XCTAssertTrue(resolve(on, nil))
        XCTAssertFalse(resolve(off, nil))
        XCTAssertTrue(resolveUseLeanSyncCore(appConfiguration: on, settings: nil, lastServerKey: nil))
    }

    /// The switch as an opening account reads it: the override and the accounts' last keys from an account manager
    /// transaction, then the key from the account's store (`accountWithId` and `standaloneStateManager` both do this).
    private func stored(_ fixture: StateSyncFixture, accountId: AccountRecordId? = nil) -> Bool? {
        guard let inputs = fixture.wait(fixture.accountManager.transaction { transaction -> LeanSyncCoreSwitchInputs in
            return leanSyncCoreSwitchInputs(transaction: transaction)
        }) else {
            return nil
        }
        return fixture.transaction { transaction -> Bool in
            return storedUseLeanSyncCore(transaction: transaction, inputs: inputs, accountId: accountId?.int64 ?? 0)
        }
    }

    private func makeRecords(_ fixture: StateSyncFixture, _ count: Int) -> [AccountRecordId] {
        return fixture.wait(fixture.accountManager.transaction { transaction -> [AccountRecordId] in
            return (0 ..< count).map { _ in transaction.createRecord([]) }
        }) ?? []
    }

    private func logOut(_ fixture: StateSyncFixture, _ id: AccountRecordId) {
        let _ = fixture.wait(fixture.accountManager.transaction { transaction -> Void in
            transaction.updateRecord(id, { record in
                return record.flatMap { AccountRecord(id: $0.id, attributes: $0.attributes + [.loggedOut(LoggedOutAccountAttribute())], temporarySessionId: nil) }
            })
        })
    }

    /// What `managedAppConfigurationUpdates` records when the server confirmed an account's configuration.
    private func recordKey(_ fixture: StateSyncFixture, _ id: AccountRecordId, _ enabled: Bool) {
        let _ = fixture.wait(updateLeanSyncCoreServerKey(accountManager: fixture.accountManager, accountId: id, enabled: enabled))
    }

    /// An account database that holds no configuration (Debug Settings ▸ Clear Database; a login, whose record keeps its
    /// id) opens on the key the account last got from the server, kept in the account manager, false too. Its own stored
    /// configuration, once it has one, wins, and the override wins over both.
    func testAStoreWithoutAConfigurationOpensOnTheAccountsLastKey() throws {
        let fixture = try StateSyncFixture(name: "lean-key-last")
        defer {
            let _ = fixture.close()
        }
        let account = self.makeRecords(fixture, 1)[0]
        XCTAssertEqual(self.stored(fixture, accountId: account), false)
        self.recordKey(fixture, account, true)
        XCTAssertEqual(self.stored(fixture, accountId: account), true)
        self.recordKey(fixture, account, false)
        XCTAssertEqual(self.stored(fixture, accountId: account), false, "the server turned it off")
        self.recordKey(fixture, account, true)
        self.setOverride(fixture, false)
        XCTAssertEqual(self.stored(fixture, accountId: account), false, "the override wins")
        self.setOverride(fixture, nil)
        fixture.seedAppConfiguration(["other_key": 1])
        XCTAssertEqual(self.stored(fixture, accountId: account), false, "the store's own configuration, without the key, wins")
    }

    /// A new account (a login's record) has no key of its own: it opens on the newest key any account got, the device's
    /// last word from the server.
    func testANewAccountOpensOnTheNewestKeyAnyAccountGot() throws {
        let fixture = try StateSyncFixture(name: "lean-key-newest")
        defer {
            let _ = fixture.close()
        }
        let accounts = self.makeRecords(fixture, 3)
        self.recordKey(fixture, accounts[0], true)
        self.recordKey(fixture, accounts[1], false)
        XCTAssertEqual(self.stored(fixture, accountId: accounts[2]), false)
        self.recordKey(fixture, accounts[0], true)
        XCTAssertEqual(self.stored(fixture, accountId: accounts[2]), true)
        XCTAssertEqual(self.stored(fixture, accountId: accounts[1]), false, "an account's own key comes first")
    }

    /// A logged-out account's key counts while no live account has one (a login after the last account logged out opens
    /// on it), and is dropped once one has; a fetch that ends after the logout records nothing.
    func testALoggedOutAccountsKeyCountsUntilALiveAccountHasOne() throws {
        let fixture = try StateSyncFixture(name: "lean-key-gone")
        defer {
            let _ = fixture.close()
        }
        let accounts = self.makeRecords(fixture, 2)
        self.recordKey(fixture, accounts[0], true)
        self.logOut(fixture, accounts[0])
        XCTAssertEqual(self.stored(fixture, accountId: accounts[1]), true)
        self.recordKey(fixture, accounts[1], false)
        let login = self.makeRecords(fixture, 1)[0]
        XCTAssertEqual(self.stored(fixture, accountId: login), false)
        self.recordKey(fixture, accounts[0], true)
        XCTAssertEqual(self.stored(fixture, accountId: login), false, "a logged-out account records nothing")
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

    /// A login has no account record yet (`switchToAuthorizedAccount` makes it, under the login's id): the key it got
    /// before authorization is kept under that id apart from the accounts' keys, decides the new account's first launch
    /// over every other account's key, outlives the other accounts' updates, and gives way to the account's own key.
    // MARK: - The one machine (`ios_lean_sync_core` 2; the one machine's phase B)

    func testTwoIsTheOneMachine() {
        for value: Any in [2, 2.0, "2"] {
            XCTAssertEqual(leanSyncCoreKeyVariant(appConfiguration: self.configuration(value)), .oneMachine, "\(value)")
        }
        for value: Any in [true, 1, "yes", 3] {
            XCTAssertEqual(leanSyncCoreKeyVariant(appConfiguration: self.configuration(value)), .core, "\(value)")
        }
        for value: Any in [false, 0, "no"] {
            XCTAssertEqual(leanSyncCoreKeyVariant(appConfiguration: self.configuration(value)), .old, "\(value)")
        }
        XCTAssertEqual(leanSyncCoreKeyVariant(appConfiguration: self.configuration(nil)), .old)
    }

    /// A one machine override reads as on (the core path) in a build that knows no `variant`; one written without the
    /// field reads as it was.
    func testTheOneMachineOverrideReadsAsOnInAnOlderBuild() throws {
        struct Older: Decodable {
            var useLeanSyncCore: Bool?
        }
        let encoded = try JSONEncoder().encode(LeanSyncCoreSettings.with(overrideVariant: .oneMachine))
        XCTAssertEqual(try JSONDecoder().decode(Older.self, from: encoded).useLeanSyncCore, true)
        XCTAssertEqual(try JSONDecoder().decode(LeanSyncCoreSettings.self, from: encoded).overrideVariant, .oneMachine)
        let olderOn = try JSONEncoder().encode(LeanSyncCoreSettings(useLeanSyncCore: true))
        XCTAssertEqual(try JSONDecoder().decode(LeanSyncCoreSettings.self, from: olderOn).overrideVariant, .core)
        let olderOff = try JSONEncoder().encode(LeanSyncCoreSettings(useLeanSyncCore: false))
        XCTAssertEqual(try JSONDecoder().decode(LeanSyncCoreSettings.self, from: olderOff).overrideVariant, .old)
    }

    /// The same for an account's last key (`LeanSyncCoreServerKeys.Key`).
    func testAOneMachineServerKeyReadsAsOnInAnOlderBuild() throws {
        struct Older: Decodable {
            var accountId: Int64
            var enabled: Bool
        }
        let encoded = try JSONEncoder().encode(LeanSyncCoreServerKeys.Key(accountId: 7, variant: .oneMachine))
        XCTAssertEqual(try JSONDecoder().decode(Older.self, from: encoded).enabled, true)
        XCTAssertEqual(try JSONDecoder().decode(LeanSyncCoreServerKeys.Key.self, from: encoded).resolvedVariant, .oneMachine)
        let olderOn = try JSONEncoder().encode(LeanSyncCoreServerKeys.Key(accountId: 7, enabled: true))
        XCTAssertEqual(try JSONDecoder().decode(LeanSyncCoreServerKeys.Key.self, from: olderOn).resolvedVariant, .core)
    }

    func testALoginsKeyDecidesItsFirstLaunch() throws {
        let fixture = try StateSyncFixture(name: "lean-key-login")
        defer {
            let _ = fixture.close()
        }
        let other = self.makeRecords(fixture, 1)[0]
        self.recordKey(fixture, other, false)
        let login = AccountRecordId(rawValue: 0x4c4f47494e)
        let _ = fixture.wait(updateLeanSyncCoreLoginKey(accountManager: fixture.accountManager, accountId: login, enabled: true))
        XCTAssertEqual(self.stored(fixture, accountId: login), true)
        self.recordKey(fixture, other, false)
        let _ = fixture.wait(fixture.accountManager.transaction { transaction -> Void in
            transaction.updateRecord(login, { _ in
                return AccountRecord(id: login, attributes: [], temporarySessionId: nil)
            })
        })
        XCTAssertEqual(self.stored(fixture, accountId: login), true, "the login is the account now")
        self.recordKey(fixture, login, false)
        XCTAssertEqual(self.stored(fixture, accountId: login), false, "its own key replaces the login's")
    }
}

/// The login's request (`UnauthorizedAccount`): `help.getAppConfig`, which the server answers over an unauthenticated
/// connection, records the configuration's key for the login's id; an error records nothing.
final class LeanSyncCoreLoginKeyTests: StateSyncTestCase {
    private let login = AccountRecordId(rawValue: 0x4c4f47494e)

    private func lastKey() -> Bool? {
        let inputs = self.fixture.wait(self.fixture.accountManager.transaction { transaction -> LeanSyncCoreSwitchInputs in
            return leanSyncCoreSwitchInputs(transaction: transaction)
        })
        return inputs?.serverKeys?.enabled(accountId: self.login.int64)
    }

    func testTheLoginsAnswerIsRecorded() {
        let config = Api.JSONValue.jsonObject(.init(value: [.jsonObjectValue(.init(key: "ios_lean_sync_core", value: .jsonBool(.init(value: .boolTrue))))]))
        self.server.on("help.getAppConfig", .result(Api.help.AppConfig.appConfig(.init(hash: 5, config: config))))
        let _ = self.fixture.wait(recordLoginLeanSyncCoreKey(accountManager: self.fixture.accountManager, accountId: self.login, network: self.network))
        XCTAssertEqual(self.lastKey(), true)
    }

    func testAnErrorRecordsNothing() {
        self.server.on("help.getAppConfig", .error(code: 400, text: "CONNECTION_NOT_INITED"))
        let _ = self.fixture.wait(recordLoginLeanSyncCoreKey(accountManager: self.fixture.accountManager, accountId: self.login, network: self.network))
        XCTAssertNil(self.lastKey())
    }
}
