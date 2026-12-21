import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// The proved history index's switch (D17; P9 of the C4a.2 plan): the server's killswitch
/// (`ios_killswitch_disable_proved_history_index`, latched in the account manager for the next launch) and Debug Settings'
/// override choose Postbox's Swift rules over the default, as `accountWithId` and the notification extension's
/// `standaloneStateManager` read them before an account's Postbox opens. The default is passed as `.lean` here, the app's
/// since C4a (Task 18), so each choice of Swift is seen.
final class ProvedHistoryIndexSwitchTests: XCTestCase {
    private func configuration(_ value: Any?) -> AppConfiguration {
        var dictionary: [String: Any] = ["other_key": 1]
        if let value {
            dictionary[provedHistoryIndexKillswitchKey] = value
        }
        return AppConfiguration(data: JSON(dictionary: dictionary), hash: 1)
    }

    /// The rules an opening account reads, with the default `defaultRules`.
    private func stored(_ fixture: StateSyncFixture, defaultRules: PostboxIndexRules = .lean) -> PostboxIndexRules? {
        return fixture.wait(fixture.accountManager.transaction { transaction -> PostboxIndexRules in
            return storedProvedHistoryIndexRules(transaction: transaction, defaultRules: defaultRules)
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

    /// What `managedAppConfigurationUpdates` records when the server confirmed an account's configuration.
    private func confirm(_ fixture: StateSyncFixture, _ id: AccountRecordId, _ value: Any?) {
        let _ = fixture.wait(updateProvedHistoryIndexKillswitch(accountManager: fixture.accountManager, accountId: id, appConfiguration: self.configuration(value)))
    }

    private func setOverride(_ fixture: StateSyncFixture, _ forcesSwiftRules: Bool) {
        let _ = fixture.wait(updateProvedHistoryIndexSettings(accountManager: fixture.accountManager, { settings in
            var settings = settings
            settings.forcesSwiftRules = forcesSwiftRules
            return settings
        }))
    }

    /// The app opens Postbox with the proved Lean index's rules unless the killswitch or the override chooses Swift (C4a,
    /// Task 18).
    func testTheDefaultIsTheProvedIndex() throws {
        XCTAssertEqual(provedHistoryIndexDefaultRules, .lean)
        let fixture = try StateSyncFixture(name: "index-switch-default")
        defer {
            let _ = fixture.close()
        }
        XCTAssertEqual(self.stored(fixture, defaultRules: provedHistoryIndexDefaultRules), .lean)
    }

    /// Any value of the killswitch disables, false and 0 included; its absence does not.
    func testAnyValueOfTheKillswitchDisables() {
        XCTAssertFalse(provedHistoryIndexKillswitchSet(appConfiguration: self.configuration(nil)))
        XCTAssertFalse(provedHistoryIndexKillswitchSet(appConfiguration: AppConfiguration(data: nil, hash: 0)))
        for value: Any in [true, false, 0, 1, "", "no", NSNull(), [String: Any](), [Any]()] {
            XCTAssertTrue(provedHistoryIndexKillswitchSet(appConfiguration: self.configuration(value)), "\(value)")
        }
    }

    /// The killswitch a configuration confirmed is latched in the account manager, so the next open, before the
    /// account's own store is read, takes the Swift rules; a configuration without it lifts the latch. Accounts that
    /// disagree take the Swift rules; a logged-out account's latch counts only while no live account has a word.
    func testKillswitchLatchesForTheNextLaunch() throws {
        let fixture = try StateSyncFixture(name: "index-switch-latch")
        defer {
            let _ = fixture.close()
        }
        let accounts = self.makeRecords(fixture, 2)
        XCTAssertEqual(self.stored(fixture), .lean, "nothing latched: the default")
        self.confirm(fixture, accounts[0], false)
        XCTAssertEqual(self.stored(fixture), .swift, "latched by a confirmed configuration (any value)")
        self.confirm(fixture, accounts[0], nil)
        XCTAssertEqual(self.stored(fixture), .lean, "the server lifted it")

        self.confirm(fixture, accounts[0], 1)
        self.confirm(fixture, accounts[1], nil)
        XCTAssertEqual(self.stored(fixture), .swift, "accounts disagree: the Swift rules")
        self.confirm(fixture, accounts[0], nil)
        XCTAssertEqual(self.stored(fixture), .lean)

        self.confirm(fixture, accounts[0], true)
        self.logOut(fixture, accounts[0])
        XCTAssertEqual(self.stored(fixture), .lean, "a logged-out account's latch gives way to a live account's word")
        self.logOut(fixture, accounts[1])
        XCTAssertEqual(self.stored(fixture), .swift, "with no live account, the last words count")
    }

    /// Debug Settings' override chooses the Swift rules whatever the killswitch says, for every account (the app's).
    func testDebugOverrideWins() throws {
        let fixture = try StateSyncFixture(name: "index-switch-override")
        defer {
            let _ = fixture.close()
        }
        let accounts = self.makeRecords(fixture, 1)
        self.setOverride(fixture, true)
        XCTAssertEqual(self.stored(fixture), .swift, "the override wins over the default")
        self.confirm(fixture, accounts[0], true)
        XCTAssertEqual(self.stored(fixture), .swift)
        self.confirm(fixture, accounts[0], nil)
        XCTAssertEqual(self.stored(fixture), .swift, "the override wins with no killswitch")
        self.setOverride(fixture, false)
        XCTAssertEqual(self.stored(fixture), .lean, "the override cleared: the default")
        XCTAssertEqual(resolveProvedHistoryIndexRules(settings: ProvedHistoryIndexSettings(forcesSwiftRules: true), killswitchLatched: false, defaultRules: .lean), .swift)
        XCTAssertEqual(resolveProvedHistoryIndexRules(settings: nil, killswitchLatched: true, defaultRules: .lean), .swift)
        XCTAssertEqual(resolveProvedHistoryIndexRules(settings: nil, killswitchLatched: false, defaultRules: .lean), .lean)
    }

    /// The rules an account's Postbox opens with through `accountPostboxOpening` (the app's `accountWithId` with
    /// `supplementary` as given, the notification extension's `standaloneStateManager` with true), the default `defaultRules`.
    private func opened(_ fixture: StateSyncFixture, defaultRules: PostboxIndexRules, supplementary: Bool) -> PostboxIndexRules? {
        let encryptionParameters = ValueBoxEncryptionParameters(
            forceEncryptionIfNoSet: false,
            key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!,
            salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!
        )
        let path = fixture.basePath + "/account-\(UUID().uuidString)"
        let postbox = fixture.wait(accountPostboxOpening(accountManager: fixture.accountManager, path: path, encryptionParameters: encryptionParameters, supplementary: supplementary, defaultIndexRules: defaultRules)
        |> mapToSignal { _, open -> Signal<PostboxResult, NoError> in
            return open
        }
        |> filter { result -> Bool in
            if case .upgrading = result {
                return false
            }
            return true
        }
        |> take(1))
        guard case let .postbox(postbox)? = postbox else {
            XCTFail("no Postbox opened (\(String(describing: postbox)))")
            return nil
        }
        return postbox.indexRules
    }

    /// An account's Postbox opens with the rules its switch read, the app's and the extension's alike: the default (here
    /// `.lean` and `.checked`, the values it may flip to), the Swift rules under the latched killswitch or the override.
    /// Nothing else pinned that the rules read reach `openPostbox`: dropping `indexRules:` there opens every account with
    /// Postbox's default, `.swift`, which this sees.
    func testAnAccountsPostboxOpensWithTheRulesItRead() throws {
        let fixture = try StateSyncFixture(name: "index-switch-open")
        defer {
            let _ = fixture.close()
        }
        let accounts = self.makeRecords(fixture, 1)
        for supplementary in [false, true] {
            XCTAssertEqual(self.opened(fixture, defaultRules: .lean, supplementary: supplementary), .lean, "supplementary \(supplementary)")
            XCTAssertEqual(self.opened(fixture, defaultRules: .checked, supplementary: supplementary), .checked, "supplementary \(supplementary)")
        }
        self.confirm(fixture, accounts[0], true)
        for supplementary in [false, true] {
            XCTAssertEqual(self.opened(fixture, defaultRules: .lean, supplementary: supplementary), .swift, "the killswitch, supplementary \(supplementary)")
        }
        self.confirm(fixture, accounts[0], nil)
        self.setOverride(fixture, true)
        for supplementary in [false, true] {
            XCTAssertEqual(self.opened(fixture, defaultRules: .lean, supplementary: supplementary), .swift, "the override, supplementary \(supplementary)")
        }
    }
}
