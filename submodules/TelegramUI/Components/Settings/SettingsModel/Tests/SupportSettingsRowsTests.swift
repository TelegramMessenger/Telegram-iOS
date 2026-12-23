import XCTest
@testable import SettingsModel

final class SupportSettingsRowsTests: XCTestCase {
    private func fullFacts() -> SettingsFacts {
        var f = SettingsFacts()
        f.isPremium = true
        f.hasUsername = false
        f.walletAvailable = true
        f.proxy = .disabled
        f.bots = [SettingsBot(id: 5, isNew: false)]
        f.newsFeedEnabled = true
        f.contactsWarning = true
        f.contextIsPremium = true
        f.starsValue = 10
        f.starsIsPositive = true
        f.tonValue = 3
        f.hasPassport = true
        return f
    }

    private func rows(_ facts: SettingsFacts, in section: SettingsSection) -> [SettingsRow] {
        return settingsSections(facts).first(where: { $0.section == section })?.rows ?? []
    }

    func testSupportAccountRows() {
        var f = self.fullFacts()
        f.isSupportAccount = true
        XCTAssertEqual(settingsSections(f).map(\.section), [.accounts, .myProfile, .proxy, .shortcuts, .advanced, .payment, .extra, .support, .logout])
        XCTAssertEqual(self.rows(f, in: .accounts), [.addAccount])
        XCTAssertEqual(self.rows(f, in: .myProfile), [.addContact])
        XCTAssertEqual(self.rows(f, in: .shortcuts), [.devices(.empty), .chatFolders])
        XCTAssertEqual(self.rows(f, in: .advanced), [.notifications(warning: false), .privacy, .dataAndStorage, .supportSettings, .appearance, .powerSaving(isOn: false), .language])
        XCTAssertEqual(self.rows(f, in: .payment), [.premium, .ton, .business])
        XCTAssertEqual(self.rows(f, in: .support), [.faq, .features])
        XCTAssertEqual(self.rows(f, in: .logout), [.logOut])
    }

    func testSupportAccountKeepsOtherAccountsAndTheSuggestion() {
        var f = self.fullFacts()
        f.isSupportAccount = true
        f.otherAccounts = [SettingsAccount(id: 7, unread: 3)]
        f.suggestion = .validatePassword
        XCTAssertEqual(self.rows(f, in: .accounts), [.account(SettingsAccount(id: 7, unread: 3)), .addAccount])
        XCTAssertEqual(self.rows(f, in: .phone), [.suggestion(.validatePassword)])
    }

    func testOrdinaryAccountHasNoSupportRows() {
        let rows = settingsSections(self.fullFacts()).flatMap(\.rows)
        XCTAssertFalse(rows.contains(.addContact))
        XCTAssertFalse(rows.contains(.supportSettings))
        XCTAssertFalse(rows.contains(.logOut))
        XCTAssertFalse(rows.contains(.addAccount))
        XCTAssertTrue(rows.contains(.myProfile))
        XCTAssertTrue(rows.contains(.askQuestion))
    }
}
