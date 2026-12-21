import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// The proved history writes' switch (phase C4b.2b): the server's killswitch (`ios_killswitch_disable_proved_history_writes`,
/// latched in the account manager for the next launch) and Debug Settings' override choose today's Swift writers over the
/// default, as an opening account reads them before its Postbox opens; a test's `PROVED_HISTORY_WRITES` wins. The default
/// is passed as `.lean` here, the app's since C4b.2b's gate, so each choice of Swift is seen.
final class ProvedHistoryWritesSwitchTests: XCTestCase {
    private func configuration(_ value: Any?) -> AppConfiguration {
        var dictionary: [String: Any] = ["other_key": 1]
        if let value {
            dictionary[provedHistoryWritesKillswitchKey] = value
        }
        return AppConfiguration(data: JSON(dictionary: dictionary), hash: 1)
    }

    private func stored(_ fixture: StateSyncFixture, defaultWrites: ProvedHistoryWrites = .lean) -> ProvedHistoryWrites? {
        return fixture.wait(fixture.accountManager.transaction { transaction -> ProvedHistoryWrites in
            return storedProvedHistoryWrites(transaction: transaction, defaultWrites: defaultWrites)
        })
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

    private func confirm(_ fixture: StateSyncFixture, _ id: AccountRecordId, _ value: Any?) {
        let _ = fixture.wait(updateProvedHistoryWritesKillswitch(accountManager: fixture.accountManager, accountId: id, appConfiguration: self.configuration(value)))
    }

    private func setOverride(_ fixture: StateSyncFixture, _ forcesSwift: Bool) {
        let _ = fixture.wait(updateProvedHistoryWritesSettings(accountManager: fixture.accountManager, { settings in
            var settings = settings
            settings.forcesSwift = forcesSwift
            return settings
        }))
    }

    /// The app runs the proved writes unless the killswitch or the override chooses Swift (C4b.2b's gate).
    func testTheDefaultIsTheProvedWrites() throws {
        XCTAssertEqual(provedHistoryWritesDefault, .lean)
        let fixture = try StateSyncFixture(name: "writes-switch-default")
        defer {
            let _ = fixture.close()
        }
        XCTAssertEqual(self.stored(fixture, defaultWrites: provedHistoryWritesDefault), .lean)
    }

    /// Any value of the killswitch disables, false and 0 included; its absence does not; the index's key is not it.
    func testAnyValueOfTheKillswitchDisables() {
        XCTAssertFalse(provedHistoryWritesKillswitchSet(appConfiguration: self.configuration(nil)))
        XCTAssertFalse(provedHistoryWritesKillswitchSet(appConfiguration: AppConfiguration(data: nil, hash: 0)))
        XCTAssertFalse(provedHistoryWritesKillswitchSet(appConfiguration: AppConfiguration(data: JSON(dictionary: [provedHistoryIndexKillswitchKey: true]), hash: 1)))
        for value: Any in [true, false, 0, 1, "", "no", NSNull(), [String: Any](), [Any]()] {
            XCTAssertTrue(provedHistoryWritesKillswitchSet(appConfiguration: self.configuration(value)), "\(value)")
        }
    }

    /// The killswitch a configuration confirmed is latched for the next launch; accounts that disagree take the Swift
    /// writers; a logged-out account's latch counts only while no live account has a word. The index's latch is apart.
    func testKillswitchLatchesForTheNextLaunch() throws {
        let fixture = try StateSyncFixture(name: "writes-switch-latch")
        defer {
            let _ = fixture.close()
        }
        let accounts = self.makeRecords(fixture, 2)
        XCTAssertEqual(self.stored(fixture), .lean, "nothing latched: the default")
        self.confirm(fixture, accounts[0], false)
        XCTAssertEqual(self.stored(fixture), .swift, "latched by a confirmed configuration (any value)")
        let indexRules = fixture.wait(fixture.accountManager.transaction { transaction -> PostboxIndexRules in
            return storedProvedHistoryIndexRules(transaction: transaction, defaultRules: .lean)
        })
        XCTAssertEqual(indexRules, .lean, "the writes' killswitch leaves the index's rules alone")
        self.confirm(fixture, accounts[0], nil)
        XCTAssertEqual(self.stored(fixture), .lean, "the server lifted it")

        self.confirm(fixture, accounts[0], 1)
        self.confirm(fixture, accounts[1], nil)
        XCTAssertEqual(self.stored(fixture), .swift, "accounts disagree: the Swift writers")
        self.confirm(fixture, accounts[0], nil)
        XCTAssertEqual(self.stored(fixture), .lean)

        self.confirm(fixture, accounts[0], true)
        self.logOut(fixture, accounts[0])
        XCTAssertEqual(self.stored(fixture), .lean, "a logged-out account's latch gives way to a live account's word")
        self.logOut(fixture, accounts[1])
        XCTAssertEqual(self.stored(fixture), .swift, "with no live account, the last words count")
    }

    /// Debug Settings' override chooses the Swift writers whatever the killswitch says.
    func testDebugOverrideWins() throws {
        let fixture = try StateSyncFixture(name: "writes-switch-override")
        defer {
            let _ = fixture.close()
        }
        let accounts = self.makeRecords(fixture, 1)
        self.setOverride(fixture, true)
        XCTAssertEqual(self.stored(fixture), .swift, "the override wins over the default")
        self.confirm(fixture, accounts[0], nil)
        XCTAssertEqual(self.stored(fixture), .swift, "the override wins with no killswitch")
        self.setOverride(fixture, false)
        XCTAssertEqual(self.stored(fixture), .lean, "the override cleared: the default")
        XCTAssertEqual(resolveProvedHistoryWrites(settings: ProvedHistoryWritesSettings(forcesSwift: true), killswitchLatched: false, defaultWrites: .lean), .swift)
        XCTAssertEqual(resolveProvedHistoryWrites(settings: nil, killswitchLatched: true, defaultWrites: .lean), .swift)
        XCTAssertEqual(resolveProvedHistoryWrites(settings: nil, killswitchLatched: false, defaultWrites: .lean), .lean)
        XCTAssertEqual(resolveProvedHistoryWrites(settings: nil, killswitchLatched: false, defaultWrites: .checked), .checked)
    }

    /// A test's `PROVED_HISTORY_WRITES` wins over what an account read; without it the read writes run.
    func testTheEnvironmentWins() {
        XCTAssertEqual(provedHistoryWritesToRun(read: .swift, environment: [:]), .swift)
        XCTAssertEqual(provedHistoryWritesToRun(read: .lean, environment: [:]), .lean)
        XCTAssertEqual(provedHistoryWritesToRun(read: .swift, environment: ["PROVED_HISTORY_WRITES": "lean"]), .lean)
        XCTAssertEqual(provedHistoryWritesToRun(read: .lean, environment: ["PROVED_HISTORY_WRITES": "swift"]), .swift)
        XCTAssertEqual(provedHistoryWritesToRun(read: .lean, environment: ["PROVED_HISTORY_WRITES": "checked"]), .checked)
        XCTAssertEqual(provedHistoryWritesToRun(read: .lean, environment: ["PROVED_HISTORY_WRITES": "other"]), .lean)
    }

    /// `accountPostboxOpening` hands out what the switch read, the app's open and the extension's alike.
    func testAnOpeningAccountReadsTheWrites() throws {
        let fixture = try StateSyncFixture(name: "writes-switch-open")
        defer {
            let _ = fixture.close()
        }
        let encryptionParameters = ValueBoxEncryptionParameters(
            forceEncryptionIfNoSet: false,
            key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!,
            salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!
        )
        let accounts = self.makeRecords(fixture, 1)
        func read(supplementary: Bool) -> ProvedHistoryWrites? {
            let path = fixture.basePath + "/account-\(UUID().uuidString)"
            return fixture.wait(accountPostboxOpening(accountManager: fixture.accountManager, path: path, encryptionParameters: encryptionParameters, supplementary: supplementary)
            |> map { inputs, _ -> ProvedHistoryWrites in
                return inputs.writes
            }
            |> take(1))
        }
        for supplementary in [false, true] {
            XCTAssertEqual(read(supplementary: supplementary), provedHistoryWritesDefault, "supplementary \(supplementary)")
        }
        self.confirm(fixture, accounts[0], true)
        for supplementary in [false, true] {
            XCTAssertEqual(read(supplementary: supplementary), .swift, "the killswitch, supplementary \(supplementary)")
        }
        // The process's writes stay the test's (`PROVED_HISTORY_WRITES`), whatever the opens read.
        XCTAssertEqual(ProvedHistoryWrites.current, ProvedHistoryWrites.fromEnvironment() ?? .swift)
    }
}
